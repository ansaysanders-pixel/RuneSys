# Unified Cargo-like CLI for RuneSys + crates.io reverse static linking.
# Subcommands: presets | init | bindings | check | build | run
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('presets', 'init', 'bindings', 'check', 'info', 'test', 'build', 'run', 'workspace')]
    [string]$Command,
    [Parameter(Position = 1)]
    [string]$Target = '',
    [string]$Name = '',
    [string]$Output = '',
    [string]$Compiler = '.\runec.exe',
    [int]$ExpectExit = 42,
    [switch]$Opt,
    [switch]$Offline
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$staticTool = Join-Path $PSScriptRoot 'rune_rust_static.ps1'

Push-Location $repoRoot
try {
    switch ($Command) {
        'presets' {
            $src = [IO.File]::ReadAllText($staticTool)
            $fnStart = $src.IndexOf('function Get-PresetCode')
            if ($fnStart -lt 0) { throw 'Could not locate Get-PresetCode in rune_rust_static.ps1' }
            $fnEnd = $src.IndexOf('function Generate-AutoReprCStructs', $fnStart)
            if ($fnEnd -lt 0) { $fnEnd = $src.Length }
            $fnText = $src.Substring($fnStart, $fnEnd - $fnStart)
            $names = @()
            foreach ($m in [regex]::Matches($fnText, "(?m)^\s*'([a-z0-9_]+)'\s*\{")) {
                $names += $m.Groups[1].Value
            }
            [pscustomobject]@{
                ok = $true
                count = $names.Count
                presets = @($names)
            } | ConvertTo-Json -Compress
        }
        'init' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 init <dir> [-Name <pkg>]' }
            $dirFull = if ([IO.Path]::IsPathRooted($Target)) { $Target } else { Join-Path $repoRoot $Target }
            $pkgName = if ($Name) { $Name } else { (Split-Path -Leaf $dirFull) -replace '[^A-Za-z0-9_]', '_' }
            if (-not $pkgName) { $pkgName = 'rune_app' }
            New-Item -ItemType Directory -Force -Path (Join-Path $dirFull 'plain_rust/src') | Out-Null
            $manifestPath = Join-Path $dirFull 'Rune.toml'
            $toml = @"
[package]
name = "$pkgName"
entry = "main.rn"
capabilities = "ffi"
opt = false

[rust-crates]

[rust-bridge]
auto_wrap = "plain_rust"
bindings = "build/${pkgName}_bindings.rn"
"@
            $libRs = @"
pub fn answer(a: u64, b: u64) -> u64 {
    a.wrapping_add(b)
}
"@
            $mainRn = @"
r4 named cap[ffi] ext[rust:rn_wrap_answer]
:u
a=lit[20]
b=lit[22]
xcall(0,a,b)
"@
            $ascii = New-Object System.Text.ASCIIEncoding
            [IO.File]::WriteAllText($manifestPath, $toml + "`n", $ascii)
            [IO.File]::WriteAllText((Join-Path $dirFull 'plain_rust/src/lib.rs'), $libRs + "`n", $ascii)
            [IO.File]::WriteAllText((Join-Path $dirFull 'main.rn'), $mainRn + "`n", $ascii)
            [pscustomobject]@{
                ok = $true
                dir = $dirFull
                name = $pkgName
                manifest = $manifestPath
            } | ConvertTo-Json -Compress
        }
        'bindings' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 bindings <Rune.toml>' }
            $out = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $Target -Compiler $Compiler -EmitBindingsOnly 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "bindings failed: $out" }
            Write-Output $out.Trim()
        }
        'check' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 check <Rune.toml>' }
            $mFull = (Resolve-Path -LiteralPath $Target).Path
            $mDir = Split-Path -Parent $mFull
            $bJsonRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $mFull -Compiler $Compiler -EmitBindingsOnly 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "bridge check failed: $bJsonRaw" }
            $bJson = $bJsonRaw.Trim() | ConvertFrom-Json
            $text = [IO.File]::ReadAllText($mFull)
            $entry = ''
            $caps = 'ffi'
            if ($text -match '(?m)^\s*entry\s*=\s*"([^"]+)"') { $entry = $Matches[1] }
            if ($text -match '(?m)^\s*capabilities\s*=\s*"([^"]+)"') { $caps = $Matches[1] }
            if (-not $entry) { throw "Missing entry in $mFull" }
            $entryFull = Join-Path $mDir $entry
            $chkOut = (& $Compiler check $entryFull "--allow-cap=$caps" 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "runec check failed: $chkOut" }
            $fmtOut = (& $Compiler fmt $entryFull "--allow-cap=$caps" 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "runec fmt failed: $fmtOut" }
            $exportNames = @{}
            foreach ($ex in $bJson.exports) {
                $exportNames[($ex -split '/')[0]] = $true
            }
            $missing = @()
            foreach ($em in [regex]::Matches($fmtOut, 'ext\[rust:([^\]]+)\]')) {
                foreach ($fnRaw in ($em.Groups[1].Value -split ',')) {
                    $fnName = $fnRaw.Trim()
                    if ($fnName -and -not $exportNames.ContainsKey($fnName)) {
                        $missing += $fnName
                    }
                }
            }
            if ($missing.Count -gt 0) {
                throw "Missing ext[rust:...] exports in bridge: $($missing -join ', ')"
            }
            [pscustomobject]@{
                ok = $true
                checked = $true
                entry = $entryFull
                exports = @($bJson.exports)
            } | ConvertTo-Json -Compress
        }
        'info' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 info <Rune.toml>' }
            $mFull = (Resolve-Path -LiteralPath $Target).Path
            $text = [IO.File]::ReadAllText($mFull)
            $pName = ''
            $entry = ''
            $crates = @()
            $presets = @()
            $sec = ''
            foreach ($rl in ($text -split "`r?`n")) {
                $t = $rl.Trim()
                if (-not $t -or $t.StartsWith('#')) { continue }
                if ($t -match '^\[([^\]]+)\]$') { $sec = $Matches[1].Trim(); continue }
                if ($sec -eq 'package') {
                    if ($t -match '^name\s*=\s*"([^"]+)"') { $pName = $Matches[1] }
                    elseif ($t -match '^entry\s*=\s*"([^"]+)"') { $entry = $Matches[1] }
                } elseif ($sec -eq 'rust-crates') {
                    $crates += $t
                } elseif ($sec -eq 'rust-bridge' -and $t -match '^presets\s*=\s*\[(.*)\]') {
                    foreach ($mm in [regex]::Matches($Matches[1], '"([^"]+)"')) { $presets += $mm.Groups[1].Value }
                }
            }
            $bJsonRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $mFull -Compiler $Compiler -EmitBindingsOnly 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "info bridge scan failed: $bJsonRaw" }
            $bJson = $bJsonRaw.Trim() | ConvertFrom-Json
            [pscustomobject]@{
                ok = $true
                name = $pName
                entry = $entry
                crates = @($crates)
                presets = @($presets)
                exports = @($bJson.exports)
            } | ConvertTo-Json -Compress
        }
        'test' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 test <Rune.toml> [-ExpectExit 42] [-Opt] [-Offline] [-Output <exe>]' }
            $chkRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath check $Target -Compiler $Compiler 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "test check failed: $chkRaw" }
            $runArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, 'run', $Target, '-Compiler', $Compiler)
            if ($Output) { $runArgs += @('-Output', $Output) }
            if ($Opt) { $runArgs += '-Opt' }
            if ($Offline) { $runArgs += '-Offline' }
            $runRaw = (& powershell @runArgs 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "test run failed: $runRaw" }
            $runObj = $runRaw.Trim() | ConvertFrom-Json
            $pass = ($runObj.exit_code -eq $ExpectExit)
            if (-not $pass) { throw "test assertion failed: exit=$($runObj.exit_code), expected $ExpectExit" }
            [pscustomobject]@{
                ok = $true
                passed = $true
                exit_code = $runObj.exit_code
                expected_exit = $ExpectExit
                bytes = $runObj.bytes
                opt = $runObj.opt
                output = $runObj.output
                pe_imports = @($runObj.pe_imports)
            } | ConvertTo-Json -Compress
        }
        'workspace' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 workspace <Workspace.toml> [-Opt] [-Offline]' }
            $wsFull = (Resolve-Path -LiteralPath $Target).Path
            $wsDir = Split-Path -Parent $wsFull
            $wsText = [IO.File]::ReadAllText($wsFull)
            $members = @()
            if ($wsText -match '(?s)members\s*=\s*\[([^\]]*)\]') {
                foreach ($mm in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                    $members += $mm.Groups[1].Value
                }
            }
            if ($members.Count -eq 0) { throw "No workspace members found in $wsFull" }
            $results = @()
            $allOk = $true
            foreach ($mem in $members) {
                $mPath = if ([IO.Path]::IsPathRooted($mem)) { $mem } elseif (Test-Path -LiteralPath (Join-Path $wsDir $mem)) { Join-Path $wsDir $mem } else { Join-Path $repoRoot $mem }
                $tArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, 'test', $mPath, '-Compiler', $Compiler)
                if ($Opt) { $tArgs += '-Opt' }
                if ($Offline) { $tArgs += '-Offline' }
                $tOut = (& powershell @tArgs 2>&1) -join "`n"
                if ($LASTEXITCODE -ne 0) {
                    $allOk = $false
                    throw "workspace member failed ($mem): $tOut"
                }
                $results += ($tOut.Trim() | ConvertFrom-Json)
            }
            [pscustomobject]@{
                ok = $allOk
                workspace = $wsFull
                member_count = $members.Count
                all_passed = $allOk
                results = @($results)
            } | ConvertTo-Json -Depth 6 -Compress
        }
        'build' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 build <Rune.toml> [-Opt] [-Offline] [-Output <exe>]' }
            $sArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $staticTool, '-Manifest', $Target, '-Compiler', $Compiler)
            if ($Output) { $sArgs += @('-Output', $Output) }
            if ($Opt) { $sArgs += '-Opt' }
            if ($Offline) { $sArgs += '-Offline' }
            $out = (& powershell @sArgs 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "build failed: $out" }
            Write-Output $out.Trim()
        }
        'run' {
            if (-not $Target) { throw 'Usage: rune_cargo.ps1 run <Rune.toml> [-Opt] [-Offline] [-Output <exe>]' }
            $sArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $staticTool, '-Manifest', $Target, '-Compiler', $Compiler)
            if ($Output) { $sArgs += @('-Output', $Output) }
            if ($Opt) { $sArgs += '-Opt' }
            if ($Offline) { $sArgs += '-Offline' }
            $out = (& powershell @sArgs 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "build failed: $out" }
            $info = $out.Trim() | ConvertFrom-Json
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & $info.output | Out-Null
            $ec = $LASTEXITCODE
            $ErrorActionPreference = $prevEap
            [pscustomobject]@{
                ok = $true
                output = $info.output
                bytes = $info.bytes
                opt = $info.opt
                exit_code = $ec
                rust_symbols = @($info.rust_symbols)
                pe_imports = @($info.pe_imports)
            } | ConvertTo-Json -Compress
        }
    }
} finally {
    Pop-Location
}
