# P14 verification suite:
# 1. Kernel L1104 --opt fget/fset fix (p13 Rect_clone & p14 4-field Color BOTH pass --opt & exit=42)
# 2. Pure zero-dep lib/std_sys.rn (OS std::thread + atomic Mutex, std::fs, loopback TCP std::net, cooperative Future::poll)
#    def & --opt -> exit=42, PE imports ONLY KERNEL32.DLL + WS2_32.DLL
# 3. Pure zero-dep N-field syn + hygienic macro_rules! expander (build/rune_syn_macro.exe, KERNEL32.DLL only)
#    4-field Color(r,g,b,a) + dual hyg_sum3! -> def & --opt exit=42, KERNEL32.DLL only
# 4. Pure zero-dep 4-pass multi-module LTO + DCE + peephole optimizer (build/rune_opt_lto2.exe, KERNEL32.DLL only)
#    7 -> 3 fns across 2 modules, 0 use[], 0 mcall, 0 mul( -> --opt exit=42, KERNEL32.DLL only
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
    Write-Host '=== P14 Suite: Kernel --opt fget/fset Fix + std_sys + N-Field syn + 4-Pass LTO2 ==='

    # 1. Verify L1104 --opt fix on P13 Rect_clone proc-macro output
    $pmExe = Join-Path $repoRoot 'build\rune_procmacro_engine.exe'
    $pmOut = Join-Path $repoRoot 'build\p14_suite_pm_opt.rn'
    $pmApp = Join-Path $repoRoot 'build\p14_suite_pm_opt.exe'
    & $pmExe 'examples\native_procmacro_hyg\input.rn' $pmOut
    if ($LASTEXITCODE -ne 0) { Fail 'rune_procmacro_engine failed' }
    $null = & $Compiler build $pmOut -o $pmApp --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'P13 Rect_clone --opt build failed (L1104 fix regressed)' }
    & $pmApp | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "P13 Rect_clone --opt exit=$LASTEXITCODE, expected 42" }
    Pass "Kernel L1104 fix: P13 Rect_clone builds & runs under --opt (exit=42, $((Get-Item $pmApp).Length) B)"

    # 2. Pure zero-dep lib/std_sys.rn (OS threads + atomic Mutex + fs + loopback TCP + Future::poll)
    $sysDef = Join-Path $repoRoot 'build\p14_suite_std_sys_def.exe'
    $sysOpt = Join-Path $repoRoot 'build\p14_suite_std_sys_opt.exe'
    $null = & $Compiler build 'examples\native_std_sys\main.rn' -o $sysDef --allow-cap=ffi,fs.r,fs.w
    if ($LASTEXITCODE -ne 0) { Fail 'std_sys def build failed' }
    $sysImp = (Read-PeImports $sysDef) -join ','
    if ($sysImp -ne 'KERNEL32.DLL,WS2_32.DLL') { Fail "std_sys unexpected imports: $sysImp" }
    & $sysDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "std_sys def exit=$LASTEXITCODE, expected 42" }
    Pass "lib/std_sys.rn (default) passed exit=42 ($((Get-Item $sysDef).Length) B, imports=$sysImp)"

    $null = & $Compiler build 'examples\native_std_sys\main.rn' -o $sysOpt --allow-cap=ffi,fs.r,fs.w --opt
    if ($LASTEXITCODE -ne 0) { Fail 'std_sys opt build failed' }
    & $sysOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "std_sys opt exit=$LASTEXITCODE, expected 42" }
    Pass "lib/std_sys.rn (--opt) passed exit=42 ($((Get-Item $sysOpt).Length) B, imports=$sysImp)"

    # 3. Pure zero-dep N-field syn + hygienic macro_rules! expander
    $synExe = Join-Path $repoRoot 'build\rune_syn_macro.exe'
    $null = & $Compiler build 'tools\rune_syn_macro.rn' -o $synExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_syn_macro.rn build failed' }
    if ((Read-PeImports $synExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_syn_macro.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_syn_macro.exe imports KERNEL32.DLL only ($((Get-Item $synExe).Length) B)"

    $synOut = Join-Path $repoRoot 'build\p14_suite_syn.rn'
    $synDef = Join-Path $repoRoot 'build\p14_suite_syn_def.exe'
    $synOpt = Join-Path $repoRoot 'build\p14_suite_syn_opt.exe'
    & $synExe 'examples\native_syn_macro\input.rn' $synOut
    if ($LASTEXITCODE -ne 0) { Fail 'rune_syn_macro.exe execution failed' }
    $synTxt = [IO.File]::ReadAllText($synOut)
    if ($synTxt -notmatch '__m0_t' -or $synTxt -notmatch '__m1_t' -or $synTxt -notmatch 'struct\[C:Color:r:8,g:8,b:8,a:8\]') {
        Fail 'syn macro expansion missing expected tokens'
    }
    $null = & $Compiler build $synOut -o $synDef --allow-cap=ffi
    if ($LASTEXITCODE -ne 0) { Fail 'syn def build failed' }
    if ((Read-PeImports $synDef) -join ',' -ne 'KERNEL32.DLL') { Fail 'syn app must import KERNEL32.DLL only' }
    & $synDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "syn def exit=$LASTEXITCODE, expected 42" }
    Pass "N-field syn Color(r,g,b,a) + dual hyg_sum3! (default) exit=42 ($((Get-Item $synDef).Length) B)"

    $null = & $Compiler build $synOut -o $synOpt --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'syn opt build failed' }
    & $synOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "syn opt exit=$LASTEXITCODE, expected 42" }
    Pass "N-field syn Color(r,g,b,a) + dual hyg_sum3! (--opt) exit=42 ($((Get-Item $synOpt).Length) B)"

    # 4. Pure zero-dep 4-pass multi-module LTO + DCE + peephole strength-reduction
    $l2Exe = Join-Path $repoRoot 'build\rune_opt_lto2.exe'
    $null = & $Compiler build 'tools\rune_opt_lto2.rn' -o $l2Exe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_opt_lto2.rn build failed' }
    if ((Read-PeImports $l2Exe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_opt_lto2.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_opt_lto2.exe imports KERNEL32.DLL only ($((Get-Item $l2Exe).Length) B)"

    $l2Merged = Join-Path $repoRoot 'build\p14_suite_lto2.rn'
    $l2App = Join-Path $repoRoot 'build\p14_suite_lto2.exe'
    & $l2Exe 'examples\native_opt_lto2\lib_a.rn' 'examples\native_opt_lto2\lib_b.rn' 'examples\native_opt_lto2\main.rn' $l2Merged
    if ($LASTEXITCODE -ne 0) { Fail 'rune_opt_lto2.exe execution failed' }
    $l2Txt = [IO.File]::ReadAllText($l2Merged)
    if ($l2Txt -match 'use\[|mcall|mul\(') { Fail "LTO2 merged output still contains use[], mcall, or mul(: $l2Txt" }
    $chkL2 = (& $Compiler check $l2Merged --allow-cap=ffi 2>&1) -join "`n"
    $chkObj = $chkL2.Trim() | ConvertFrom-Json
    if (-not $chkObj.ok -or $chkObj.fns -ne 3) { Fail "Expected 3 surviving fns after 2-module DCE, got $($chkObj.fns)" }
    $null = & $Compiler build $l2Merged -o $l2App --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'LTO2 app build failed' }
    if ((Read-PeImports $l2App) -join ',' -ne 'KERNEL32.DLL') { Fail 'LTO2 app must import KERNEL32.DLL only' }
    & $l2App | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "LTO2 app exit=$LASTEXITCODE, expected 42" }
    Pass "4-pass LTO2 stripped 7->3 fns (0 use[], 0 mcall, 0 mul() & ran exit=42 ($((Get-Item $l2App).Length) B, KERNEL32.DLL only)"

    # Invariants
    if ((Get-Content -LiteralPath (Join-Path $repoRoot 'compiler\runec.RuneSys')).Count -ne 1824) { Fail 'compiler/runec.RuneSys != 1824 lines' }
    Pass 'Invariant: compiler/runec.RuneSys == 1,824 lines'
    if ((Get-Item -LiteralPath (Join-Path $repoRoot 'docs\API.csv')).Length -ne 37150) { Fail 'docs/API.csv != 37150 B' }
    Pass 'Invariant: docs/API.csv == 37,150 B'

    Write-Host "P14_ALL_PASS checks=$passed"
} finally {
    Pop-Location
}
