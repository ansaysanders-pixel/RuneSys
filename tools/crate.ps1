# Build a trusted Rust cdylib and a RuneSys client, emit RuneSys bindings, or scaffold a new adapter.
[CmdletBinding()]
param(
    [string]$Manifest='interop/crates/Cargo.toml',
    [string]$Source='interop/crates/main.rn',
    [string]$Compiler='.\runec.exe',
    [string]$OutputDirectory='build/crate-demo',
    [string]$TargetDirectory='bootstrap/out/crate-target',
    [string[]]$Features=@(),
    [switch]$NoDefaultFeatures,
    [switch]$AllFeatures,
    [switch]$Fetch,
    [switch]$Opt,
    [string]$Capabilities='ffi',
    [string]$EmitBindings='',
    [string]$InitAdapter='',
    [string]$Crate='',
    [string]$FromManifest=''
)
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if ($FromManifest) {
        $rmPath = (Resolve-Path -LiteralPath $FromManifest).Path
        $rmDir = Split-Path -Parent $rmPath
        $rmText = [IO.File]::ReadAllText($rmPath)
        $section = ''
        $entryRel = ''
        $cargoRel = 'Cargo.toml'
        $declared = [ordered]@{}
        foreach ($ln in ($rmText -split "`r?`n")) {
            $t = ($ln -replace '#.*$', '').Trim()
            if (-not $t) { continue }
            if ($t -match '^\[([^\]]+)\]$') { $section = $Matches[1].Trim(); continue }
            if ($t -match '^"?([A-Za-z0-9_-]+)"?\s*=\s*"([^"]+)"$') {
                $k = $Matches[1]; $v = $Matches[2]
                if ($section -eq 'package' -and $k -eq 'entry') { $entryRel = $v }
                elseif ($section -eq 'rust-crates') {
                    if ($k -eq 'manifest') { $cargoRel = $v }
                    else { $declared[$k] = $v }
                }
            }
        }
        if (-not $entryRel) { throw "Missing [package] entry in $FromManifest" }
        $Manifest = Join-Path $rmDir $cargoRel
        $Source = Join-Path $rmDir $entryRel
        if (-not (Test-Path -LiteralPath $Manifest)) { throw "Missing Rust adapter manifest $Manifest" }
        $cargoTxt = [IO.File]::ReadAllText($Manifest)
        foreach ($dk in $declared.Keys) {
            if ($cargoTxt -notmatch ("(?m)^" + [regex]::Escape($dk) + "\s*=")) {
                throw "E_CRATE_MANIFEST: [rust-crates] declares '$dk' missing from $Manifest"
            }
        }
    }
    if ($InitAdapter) {
        if (-not $Crate -or $Crate -notmatch '^([A-Za-z0-9_-]+)@([0-9]+\.[0-9]+\.[0-9]+)$') {
            throw 'Specify -Crate <name@X.Y.Z> with -InitAdapter <dir>'
        }
        $cName = $Matches[1]
        $cVer = $Matches[2]
        $pkgName = ($cName -replace '_', '-') + '-adapter'
        $libName = ($cName -replace '-', '_') + '_adapter'
        New-Item -ItemType Directory -Force -Path (Join-Path $InitAdapter 'src') | Out-Null
        @"
[package]
name = "$pkgName"
version = "0.1.0"
edition = "2021"
publish = false

[lib]
name = "$libName"
crate-type = ["cdylib"]

[dependencies]
$cName = "=$cVer"

[profile.release]
panic = "abort"

[workspace]
"@ | Set-Content -LiteralPath (Join-Path $InitAdapter 'Cargo.toml') -Encoding ascii
        @"
//! Generated RuneSys adapter for $cName@$cVer.
#[no_mangle]
pub extern "system" fn rune_adapter_ping(x: u64) -> u64 {
    x
}
"@ | Set-Content -LiteralPath (Join-Path $InitAdapter 'src/lib.rs') -Encoding ascii
        Write-Output ([pscustomobject]@{ ok=$true; dir=$InitAdapter; library="$libName.dll"; crate="$cName@$cVer" })
        return
    }

    if ($EmitBindings) {
        $manifestFile = (Resolve-Path -LiteralPath $Manifest).Path
        $crateDir = Split-Path -Parent $manifestFile
        $toml = [IO.File]::ReadAllText($manifestFile)
        $libName = 'rune_bridge'
        if ($toml -match '(?m)^name\s*=\s*"([^"]+)"') { $libName = ($Matches[1] -replace '-', '_') }
        if ($toml -match '(?s)\[lib\].*?name\s*=\s*"([^"]+)"') { $libName = $Matches[1] }
        $dllFile = "$libName.dll"
        $libRs = Join-Path $crateDir 'src/lib.rs'
        if (-not (Test-Path -LiteralPath $libRs)) { throw "Missing $libRs" }
        $rsText = [IO.File]::ReadAllText($libRs)
        $fnMatches = [regex]::Matches($rsText, '(?s)#\[no_mangle\]\s*(?:unsafe\s+)?pub\s+(?:unsafe\s+)?extern\s+"(?:system|C)"\s+fn\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)\s*(?:->\s*([A-Za-z0-9_]+))?')
        if (-not $fnMatches.Count) { throw "No #[no_mangle] extern fns found in $libRs" }
        $names = @()
        $helpers = @()
        $idx = 0
        foreach ($m in $fnMatches) {
            $fnName = $m.Groups[1].Value
            $paramsRaw = $m.Groups[2].Value.Trim()
            $names += $fnName
            $pCount = 0
            if ($paramsRaw) {
                $pCount = @($paramsRaw -split ',' | Where-Object { $_.Trim() }).Count
            }
            $sig = ('u' * $pCount) + ':u'
            $args = if ($pCount -gt 0) { ',' + ((0..($pCount - 1)) -join ',') } else { '' }
            $helpers += "$sig xcall($idx$args)"
            $idx++
        }
        $outLines = @("r4 named cap[ffi] ext[$dllFile`:$($names -join ',')]")
        $outLines += $helpers
        $outLines += ':u lit[0]'
        $outParent = Split-Path -Parent $EmitBindings
        if ($outParent) { New-Item -ItemType Directory -Force -Path $outParent | Out-Null }
        ($outLines -join "`n") + "`n" | Set-Content -LiteralPath $EmitBindings -Encoding ascii
        Write-Output ([pscustomobject]@{ ok=$true; bindings=$EmitBindings; library=$dllFile; exports=$names })
        return
    }

    if($AllFeatures -and ($NoDefaultFeatures -or $Features.Count)){throw 'Choose -AllFeatures or explicit features'}
    $target='x86_64-pc-windows-msvc'
    $manifestFile=(Resolve-Path -LiteralPath $Manifest).Path
    $compilerFile=(Resolve-Path -LiteralPath $Compiler).Path
    $src=(Resolve-Path -LiteralPath $Source).Path
    $common=@('--manifest-path',$manifestFile,'--locked')
    $flags=@()
    if($AllFeatures){$flags+='--all-features'}
    if($NoDefaultFeatures){$flags+='--no-default-features'}
    if($Features.Count){$flags+=@('--features',($Features -join ','))}
    if($Fetch){
        & cargo fetch @common --target $target
        if($LASTEXITCODE){throw 'cargo fetch failed'}
    }
    $meta=& cargo metadata @common @flags --offline --format-version 1 --filter-platform $target
    if($LASTEXITCODE){throw 'cargo metadata failed'}
    $meta=$meta|ConvertFrom-Json
    $rootId=$meta.resolve.root
    if(!$rootId){throw 'Specify a concrete package manifest, not a virtual workspace'}
    $pkg=@($meta.packages|Where-Object {$_.id -eq $rootId})
    $targets=@($pkg.targets|Where-Object {$_.crate_types -contains 'cdylib'})
    if($targets.Count -ne 1){throw 'The adapter needs one [lib] target with crate-type = ["cdylib"]'}
    $name=$targets[0].name
    $dllFile="$name.dll"
    $text=[IO.File]::ReadAllText($src)
    $decl=[regex]::Matches($text,'(?i)ext\['+[regex]::Escape($dllFile)+':([a-z0-9_,]+)\]')
    if(!$decl.Count){throw "Missing ext[$dllFile...] in the RuneSys entry"}
    # Ensure MSVC link.exe is available for Cargo cdylib builds
    if (-not (Get-Command link.exe -ErrorAction SilentlyContinue)) {
        $vcvars = 'C:\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
        if (Test-Path $vcvars) {
            $envOut = cmd /c "`"$vcvars`" >nul 2>&1 && set"
            foreach ($line in $envOut) {
                $eq = $line.IndexOf('=')
                if ($eq -gt 0) {
                    $k = $line.Substring(0, $eq)
                    $v = $line.Substring($eq + 1)
                    [Environment]::SetEnvironmentVariable($k, $v, 'Process')
                }
            }
        }
    }
    $json=& cargo build @common @flags --release --lib --offline --target $target --target-dir $TargetDirectory --message-format=json-render-diagnostics
    if($LASTEXITCODE){throw 'Cargo adapter build failed'}
    $messages=$json|ForEach-Object {$_|ConvertFrom-Json}
    $libs=@($messages|Where-Object {$_.reason -eq 'compiler-artifact' -and $_.package_id -eq $rootId}|
        ForEach-Object {$_.filenames}|Where-Object {[IO.Path]::GetFileName($_) -eq $dllFile})
    if($libs.Count -ne 1){throw "Expected one $dllFile artifact"}
    # Inspect named exports before publishing. Do not run DLL initialization in the build tool.
    $dll=[IO.File]::ReadAllBytes($libs[0])
    $pe=[BitConverter]::ToUInt32($dll,60)
    if([BitConverter]::ToUInt32($dll,$pe) -ne 17744 -or [BitConverter]::ToUInt16($dll,$pe+4) -ne 34404 -or [BitConverter]::ToUInt16($dll,$pe+24) -ne 523){throw 'Expected an AMD64 PE32+ DLL'}
    $sectionCount=[BitConverter]::ToUInt16($dll,$pe+6)
    $sections=$pe+24+[BitConverter]::ToUInt16($dll,$pe+20)
    function Get-RuneExportOffset([long]$rva){
        for($index=0;$index -lt $sectionCount;$index++){
            $section=$sections+40*$index
            $start=[BitConverter]::ToUInt32($dll,$section+12)
            $size=[BitConverter]::ToUInt32($dll,$section+16)
            if($rva -ge $start -and $rva -lt $start+$size){
                return [BitConverter]::ToUInt32($dll,$section+20)+($rva-$start)
            }
        }
        throw 'Invalid export directory'
    }
    $dir=Get-RuneExportOffset ([BitConverter]::ToUInt32($dll,$pe+136))
    $count=[BitConverter]::ToUInt32($dll,$dir+24)
    $offset=Get-RuneExportOffset ([BitConverter]::ToUInt32($dll,$dir+32))
    $exports=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt $count;$i++){
        $at=Get-RuneExportOffset ([BitConverter]::ToUInt32($dll,$offset+4*$i))
        $end=[Array]::IndexOf($dll,[byte]0,[int]$at)
        if($end -lt $at){throw 'Invalid export name'}
        [void]$exports.Add([Text.Encoding]::ASCII.GetString($dll,$at,$end-$at))
    }
    foreach($group in $decl){foreach($symbol in $group.Groups[1].Value.Split(',')){
        if(!$exports.Contains($symbol)){throw "E_CRATE_EXPORT $dllFile $symbol"}
    }}
    $dir='bootstrap/out/client-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $client=@('build',$Source,'-o',"$dir/app.exe","--allow-cap=$Capabilities")
    if($Opt){$client+='--opt'}
    $report=& $compilerFile @client
    if($LASTEXITCODE -or !($report|ConvertFrom-Json).built){throw "runec failed $report"}
    $lock=Join-Path $meta.workspace_root 'Cargo.lock'
    $evidence=[ordered]@{
        target=$target
        crates=@($meta.packages|ForEach-Object {"$($_.name)@$($_.version)"})
        features=@(($meta.resolve.nodes|Where-Object {$_.id -eq $rootId}).features)
        lock_sha256=(Get-FileHash -LiteralPath $lock).Hash
        compiler_sha256=(Get-FileHash -LiteralPath $compilerFile).Hash
        library=$dllFile
        library_sha256=(Get-FileHash -LiteralPath $libs[0]).Hash
        client_sha256=(Get-FileHash -LiteralPath "$dir/app.exe").Hash
    }
    New-Item -ItemType Directory -Force -Path $OutputDirectory|Out-Null
    Copy-Item -LiteralPath $libs[0] -Destination (Join-Path $OutputDirectory $dllFile) -Force
    Copy-Item -LiteralPath "$dir/app.exe" -Destination (Join-Path $OutputDirectory 'app.exe') -Force
    $evidence|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $OutputDirectory 'crate-build.json') -Encoding ascii
    [pscustomobject]$evidence
} finally {Pop-Location}
