# P12 verification suite:
# 1. Sound self-hosted kernel fix: std/env.rn check & mir PASS without touching std/env.rn,
#    while call/icall UAF soundness stays strictly enforced (E_MIR_INVALIDATED)
# 2. Pure zero-dep native build.rn executor & TokenStream derive host (build/rune_build_runner.exe, KERNEL32.DLL only)
# 3. Pure zero-dep cross-module whole-program flattening optimizer (build/rune_wpo.exe, KERNEL32.DLL only)
# 4. 60 offline-verified presets + rune_cargo.ps1 workspace orchestrating 3 multi-crate members (def + -Opt, exit=42, zero custom DLLs)
[CmdletBinding()]
param(
    [string]$Compiler = '.\runec.exe'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
$passed = 0

function Pass([string]$Msg) {
    $script:passed++
    Write-Host "  [PASS] $Msg"
}

function Fail([string]$Msg) {
    throw "FAIL: $Msg"
}

function Read-PeImports([string]$ExePath) {
    $bytes = [IO.File]::ReadAllBytes($ExePath)
    $peOff = [BitConverter]::ToInt32($bytes, 0x3C)
    $optOff = $peOff + 24
    $impRva = [BitConverter]::ToUInt32($bytes, $optOff + 120)
    $numSec = [BitConverter]::ToUInt16($bytes, $peOff + 6)
    $optSz = [BitConverter]::ToUInt16($bytes, $peOff + 20)
    $secOff = $optOff + $optSz
    $rvaToOff = {
        param([uint32]$rva)
        for ($i = 0; $i -lt $numSec; $i++) {
            $s = $secOff + $i * 40
            $va = [BitConverter]::ToUInt32($bytes, $s + 12)
            $vs = [BitConverter]::ToUInt32($bytes, $s + 8)
            $raw = [BitConverter]::ToUInt32($bytes, $s + 20)
            $rsz = [BitConverter]::ToUInt32($bytes, $s + 16)
            $span = [Math]::Max($vs, $rsz)
            if ($rva -ge $va -and $rva -lt ($va + $span)) { return [int]($raw + ($rva - $va)) }
        }
        throw "Unmapped RVA $rva"
    }
    $dlls = @()
    if ($impRva -ne 0) {
        $off = & $rvaToOff $impRva
        while ($true) {
            $nameRva = [BitConverter]::ToUInt32($bytes, $off + 12)
            if ($nameRva -eq 0) { break }
            $no = & $rvaToOff $nameRva
            $ne = $no
            while ($ne -lt $bytes.Length -and $bytes[$ne] -ne 0) { $ne++ }
            $dlls += [Text.Encoding]::ASCII.GetString($bytes, $no, $ne - $no).ToUpperInvariant()
            $off += 20
        }
    }
    return @($dlls | Sort-Object -Unique)
}

try {
    Write-Host '=== P12 Suite: std/env.rn MIR Fix + Zero-Dep build.rn Runner + WPO Flattener + 60 Presets Workspace ==='

    # 1. std/env.rn check & mir PASS + UAF soundness preserved
    $chkEnv = (& $Compiler check 'std\env.rn' --allow-cap=ffi 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0 -or $chkEnv -notmatch '"ok":true') { Fail "std/env.rn check failed: $chkEnv" }
    Pass 'std/env.rn passes runec.exe check --allow-cap=ffi (untouched stdlib!)'

    $mirEnv = (& $Compiler mir 'std\env.rn' --allow-cap=ffi 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0 -or $mirEnv -notmatch '"ok":true') { Fail "std/env.rn mir failed: $mirEnv" }
    Pass "std/env.rn passes runec.exe mir --allow-cap=ffi ($($mirEnv.Length) B JSON)"

    $uafTmp = Join-Path $env:TEMP "p12_uaf_neg_$PID.rn"
    [IO.File]::WriteAllText($uafTmp, "r4 named cap[ffi]`nu:u ret(0)`n:u n=lit[16] a=mnew(n) p=mptr(a) q=call(0,p) mfree(a) prq(q)`n", [Text.ASCIIEncoding]::new())
    $uafOut = (& $Compiler check $uafTmp --allow-cap=ffi 2>&1) -join "`n"
    $uafEc = $LASTEXITCODE
    Remove-Item -LiteralPath $uafTmp -Force -ErrorAction SilentlyContinue
    if ($uafEc -ne 1 -or $uafOut -notmatch 'E_MIR_INVALIDATED') { Fail "UAF soundness regressed: $uafEc $uafOut" }
    Pass 'UAF soundness preserved: call(0,p)+mfree(a)+prq(q) rejected with E_MIR_INVALIDATED'

    # 2. Pure zero-dep native build.rn executor & TokenStream derive host
    $runnerExe = Join-Path $repoRoot 'build\rune_build_runner.exe'
    $null = & $Compiler build 'tools\rune_build_runner.rn' -o $runnerExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_build_runner.rn build failed' }
    if ((Read-PeImports $runnerExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_build_runner.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_build_runner.exe imports KERNEL32.DLL only ($((Get-Item $runnerExe).Length) B)"

    $bOutRn = Join-Path $repoRoot 'build\p12_suite_build_out.rn'
    $bAppExe = Join-Path $repoRoot 'build\p12_suite_build_app.exe'
    & $runnerExe 'examples\native_build_script\build.rn' 'examples\native_build_script\app.rn' $bOutRn
    if ($LASTEXITCODE -ne 0) { Fail 'rune_build_runner.exe execution failed' }
    $null = & $Compiler build $bOutRn -o $bAppExe --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'build_script app build failed' }
    if ((Read-PeImports $bAppExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'build_script app must import KERNEL32.DLL only' }
    & $bAppExe | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "build_script app exit=$LASTEXITCODE, expected 42" }
    Pass "build.rn + TokenStream derive app ran with exit=42 ($((Get-Item $bAppExe).Length) B, KERNEL32.DLL only)"

    # 3. Pure zero-dep cross-module WPO flattener
    $wpoExe = Join-Path $repoRoot 'build\rune_wpo.exe'
    $null = & $Compiler build 'tools\rune_wpo.rn' -o $wpoExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_wpo.rn build failed' }
    if ((Read-PeImports $wpoExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_wpo.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_wpo.exe imports KERNEL32.DLL only ($((Get-Item $wpoExe).Length) B)"

    $wpoMerged = Join-Path $repoRoot 'build\p12_suite_wpo_merged.rn'
    $wpoAppExe = Join-Path $repoRoot 'build\p12_suite_wpo_app.exe'
    & $wpoExe 'examples\native_wpo_app\math_lib.rn' 'examples\native_wpo_app\main.rn' $wpoMerged
    if ($LASTEXITCODE -ne 0) { Fail 'rune_wpo.exe execution failed' }
    $mergedTxt = [IO.File]::ReadAllText($wpoMerged)
    if ($mergedTxt -match 'use\[|mcall') { Fail "WPO merged output still contains use[] or mcall: $mergedTxt" }
    $null = & $Compiler build $wpoMerged -o $wpoAppExe --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'WPO app build failed' }
    if ((Read-PeImports $wpoAppExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'WPO app must import KERNEL32.DLL only' }
    & $wpoAppExe | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "WPO app exit=$LASTEXITCODE, expected 42" }
    Pass "WPO-flattened app (0 use[] / 0 mcall) ran with exit=42 ($((Get-Item $wpoAppExe).Length) B, KERNEL32.DLL only)"

    # 4. 60 offline presets + workspace CLI (def + -Opt)
    $cli = Join-Path $repoRoot 'tools\rune_cargo.ps1'
    $preRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli presets 2>&1) -join "`n"
    $pre = $preRaw.Trim() | ConvertFrom-Json
    if (-not $pre.ok -or $pre.count -ne 60) { Fail "Expected 60 presets, got $($pre.count)" }
    foreach ($req in @('log','lazy_static','proc_macro2','quote','unicode_width','itoa','semver','memchr','ryu','aho_corasick')) {
        if ($pre.presets -notcontains $req) { Fail "Missing P12 preset '$req'" }
    }
    Pass 'rune_cargo.ps1 presets reports exactly 60 offline-verified presets'

    $wsManifest = Join-Path $repoRoot 'examples\rust_static_workspace\Workspace.toml'
    $wsDefRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli workspace $wsManifest -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "workspace (def) failed: $wsDefRaw" }
    $wsDef = $wsDefRaw.Trim() | ConvertFrom-Json
    if (-not $wsDef.all_passed -or $wsDef.member_count -ne 3) { Fail "workspace (def) invalid: $wsDefRaw" }
    Pass 'rune_cargo.ps1 workspace (default, offline) passed all 3 members (exit=42)'

    $wsOptRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli workspace $wsManifest -Opt -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "workspace (-Opt) failed: $wsOptRaw" }
    $wsOpt = $wsOptRaw.Trim() | ConvertFrom-Json
    if (-not $wsOpt.all_passed -or $wsOpt.member_count -ne 3) { Fail "workspace (-Opt) invalid: $wsOptRaw" }
    Pass 'rune_cargo.ps1 workspace (-Opt, offline) passed all 3 members (exit=42)'

    $allowedDlls = @('KERNEL32.DLL','USER32.DLL','GDI32.DLL','WS2_32.DLL','ADVAPI32.DLL','BCRYPT.DLL','BCRYPTPRIMITIVES.DLL','COMBASE.DLL','CRYPT32.DLL','NTDLL.DLL','SHELL32.DLL','OLE32.DLL','USERENV.DLL','VCRUNTIME140.DLL','API-MS-WIN-CRT-RUNTIME-L1-1-0.DLL','API-MS-WIN-CRT-STDIO-L1-1-0.DLL','API-MS-WIN-CRT-MATH-L1-1-0.DLL','API-MS-WIN-CRT-HEAP-L1-1-0.DLL','API-MS-WIN-CRT-STRING-L1-1-0.DLL','API-MS-WIN-CRT-LOCALE-L1-1-0.DLL','API-MS-WIN-CRT-CONVERT-L1-1-0.DLL','API-MS-WIN-CRT-FILESYSTEM-L1-1-0.DLL','API-MS-WIN-CRT-TIME-L1-1-0.DLL','API-MS-WIN-CRT-ENVIRONMENT-L1-1-0.DLL','API-MS-WIN-CRT-UTILITY-L1-1-0.DLL','API-MS-WIN-CORE-SYNCH-L1-2-0.DLL')
    foreach ($res in $wsDef.results) {
        foreach ($imp in $res.pe_imports) {
            if ($imp -notin $allowedDlls) { Fail "Unexpected custom DLL import in workspace member: $imp" }
        }
    }
    Pass 'All 3 workspace member binaries contain zero custom DLL imports'

    # Invariants
    if ((Get-Content -LiteralPath (Join-Path $repoRoot 'compiler\runec.RuneSys')).Count -ne 1824) { Fail 'compiler/runec.RuneSys != 1824 lines' }
    Pass 'Invariant: compiler/runec.RuneSys == 1,824 lines'
    if ((Get-Item -LiteralPath (Join-Path $repoRoot 'docs\API.csv')).Length -ne 37150) { Fail 'docs/API.csv != 37150 B' }
    Pass 'Invariant: docs/API.csv == 37,150 B'

    Write-Host "P12_ALL_PASS checks=$passed"
} finally {
    Pop-Location
}
