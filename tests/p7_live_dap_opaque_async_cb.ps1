# P7 verification suite:
# 1. Kernel L1654 7 new inference prefixes (rem/shl/shr/sptr/cptr/mget/mgetq -> gcall(id,_,var))
# 2. Offline examples/rust_static_async_opaque (bincode + dashmap + parking_lot + num-bigint + uuid + toml + auto_wrap v3: opaque ScoreBag handles + auto _free + pub async fn + RuneSys cb(0) callback)
# 3. Live Win32 DAP v2 session (tools/rune_dap.ps1: DEBUG_ONLY_THIS_PROCESS, INT3 0xCC, Trap Flag 0x100 single-step, dbghelp.dll, live x86-64 CONTEXT registers scope 3, next step event)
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

function Send-Frame($Stream, [hashtable]$Obj) {
    $enc = New-Object System.Text.UTF8Encoding($false)
    $json = $Obj | ConvertTo-Json -Depth 10 -Compress
    $body = $enc.GetBytes($json)
    $hdr = $enc.GetBytes("Content-Length: $($body.Length)`r`n`r`n")
    $Stream.Write($hdr, 0, $hdr.Length)
    $Stream.Write($body, 0, $body.Length)
    $Stream.Flush()
}

function Read-Frame($Stream) {
    $hdrBuf = New-Object System.Collections.Generic.List[byte]
    $st = 0
    while ($true) {
        $b = $Stream.ReadByte()
        if ($b -lt 0) { return $null }
        $hdrBuf.Add([byte]$b)
        if ($st -eq 0 -and $b -eq 13) { $st = 1 }
        elseif ($st -eq 1 -and $b -eq 10) { $st = 2 }
        elseif ($st -eq 2 -and $b -eq 13) { $st = 3 }
        elseif ($st -eq 3 -and $b -eq 10) { break }
        elseif ($b -eq 13) { $st = 1 }
        else { $st = 0 }
    }
    $hs = [Text.Encoding]::ASCII.GetString($hdrBuf.ToArray())
    if ($hs -notmatch 'Content-Length:\s*(\d+)') { return $null }
    $len = [int]$Matches[1]
    $buf = New-Object byte[] $len
    $r = 0
    while ($r -lt $len) {
        $n = $Stream.Read($buf, $r, $len - $r)
        if ($n -le 0) { return $null }
        $r += $n
    }
    return ([Text.Encoding]::UTF8.GetString($buf) | ConvertFrom-Json)
}

try {
    Write-Host '=== P7 Suite: L1654 Complete Inference + Async/Opaque/Callback auto_wrap v3 + 6 New Presets + Live Win32 DAP v2 ==='

    # 1. Kernel P7 L1654 7 new inference prefixes
    $infSrc = @"
r4 named cap[ffi]
gfn[id:T] T:T ret(0) endgfn
:u
c0=lit[0]
c1=lit[1]
c2=lit[2]
c3=lit[3]
c5=lit[5]
c8=lit[8]
c10=lit[10]
c17=lit[17]
c42=lit[42]
c53=lit[53]
v_rem=rem(c17,c10)
v_shl=shl(c3,c2)
v_shr=shr(v_shl,c1)
txt=bytes[4142]
v_sptr=sptr(txt)
cl=cell(c5)
v_cptr=cptr(cl)
mb=mnew(c8)
msetlen(mb,c8)
mset(mb,c0,c10)
msetq(mb,c0,c17)
v_mg=mget(mb,c0)
v_mgq=mgetq(mb,c0)
i1=gcall(id,_,v_rem)
i2=gcall(id,_,v_shl)
i3=gcall(id,_,v_shr)
i4=gcall(id,_,v_sptr)
i5=gcall(id,_,v_cptr)
i6=gcall(id,_,v_mg)
i7=gcall(id,_,v_mgq)
t1=add(i1,i2)
t2=add(t1,i3)
t3=add(t2,i7)
ok_val=eq(t3,c42)
ok_mg=eq(i6,c17)
ok_p1=lt(c0,i4)
ok_p2=lt(c0,i5)
mfree(mb)
res=cell(c42)
if(ok_val)
else
store(res,c1)
end
if(ok_mg)
else
store(res,c2)
end
if(ok_p1)
else
store(res,c3)
end
if(ok_p2)
else
store(res,c5)
end
load(res)
"@
    $infFile = Join-Path $env:TEMP 'p7_infer.rn'
    $infDef = Join-Path $env:TEMP 'p7_infer_def.exe'
    $infOpt = Join-Path $env:TEMP 'p7_infer_opt.exe'
    [IO.File]::WriteAllText($infFile, $infSrc, [Text.ASCIIEncoding]::new())
    & $Compiler build $infFile -o $infDef --allow-cap=ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'Kernel P7 inference build (default)' }
    Pass 'Kernel P7 L1654 7-prefix inference build (default)'
    & $infDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "Kernel P7 inference default exit=$LASTEXITCODE expected 42" }
    Pass 'Kernel P7 L1654 7-prefix inference exits 42 (default)'
    & $Compiler build $infFile --opt -o $infOpt --allow-cap=ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'Kernel P7 inference build (--opt)' }
    Pass 'Kernel P7 L1654 7-prefix inference build (--opt)'
    & $infOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "Kernel P7 inference opt exit=$LASTEXITCODE expected 42" }
    Pass 'Kernel P7 L1654 7-prefix inference exits 42 (--opt)'
    Remove-Item $infFile,$infDef,$infOpt -Force -ErrorAction SilentlyContinue

    # 2. Offline examples/rust_static_async_opaque (def + --opt)
    $staticTool = Join-Path $repoRoot 'tools\rune_rust_static.ps1'
    $manifest = Join-Path $repoRoot 'examples\rust_static_async_opaque\Rune.toml'
    $outDef = Join-Path $repoRoot 'build\rust_static_async_opaque.exe'
    $outOpt = Join-Path $repoRoot 'build\rust_static_async_opaque_opt.exe'
    $bindFile = Join-Path $repoRoot 'examples\rust_static_async_opaque\deps\async_opaque_rs.rn'

    $bDef = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outDef -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_async_opaque def build failed: $bDef" }
    Pass 'Offline rust_static_async_opaque build (default)'
    if ($bDef -notmatch 'single-pass-native-coff') { Fail "Missing single-pass-native-coff: $bDef" }
    Pass 'rust_static_async_opaque uses single-pass-native-coff'

    $bindTxt = [IO.File]::ReadAllText($bindFile)
    foreach ($sym in @('rs_bincode_roundtrip_sum','rs_dashmap_sum','rs_parking_lot_mutex_add','rs_bigint_mul_mod','rs_uuid_parse_ok','rs_toml_get_u64','rn_wrap_ScoreBag_free','rn_wrap_ScoreBag_new','rn_wrap_ScoreBag_push','rn_wrap_ScoreBag_total','rn_wrap_async_compute_bonus','rn_wrap_apply_cb')) {
        if (-not $bindTxt.Contains($sym)) { Fail "Missing binding '$sym' in $bindFile" }
    }
    Pass 'All 12 async_opaque bindings generated (6 presets + opaque handle + async fn + cb)'

    & $outDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_async_opaque (def) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_async_opaque (default) exits 42'
    $impDef = Read-PeImports $outDef
    if ($impDef | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in async_opaque def: $($impDef -join ',')" }
    Pass 'rust_static_async_opaque (default) has zero custom DLL imports'

    $bOpt = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outOpt -Opt -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_async_opaque opt build failed: $bOpt" }
    Pass 'Offline rust_static_async_opaque build (--opt)'
    & $outOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_async_opaque (--opt) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_async_opaque (--opt) exits 42'
    $impOpt = Read-PeImports $outOpt
    if ($impOpt | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in async_opaque opt: $($impOpt -join ',')" }
    Pass 'rust_static_async_opaque (--opt) has zero custom DLL imports'

    # 3. Live Win32 DAP v2 session (INT3 + Trap Flag single-step + dbghelp.dll + live registers)
    $dapSrc = Join-Path $env:TEMP 'p7_dap_live.rn'
    [IO.File]::WriteAllText($dapSrc, "r4 named const[ANSWER=42]`n:u`nconst(ANSWER)`n", [Text.ASCIIEncoding]::new())
    $dapPsi = New-Object System.Diagnostics.ProcessStartInfo
    $dapPsi.FileName = 'powershell.exe'
    $dapPsi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$repoRoot\tools\rune_dap.ps1`""
    $dapPsi.WorkingDirectory = $repoRoot
    $dapPsi.UseShellExecute = $false
    $dapPsi.RedirectStandardInput = $true
    $dapPsi.RedirectStandardOutput = $true
    $dapPsi.RedirectStandardError = $true
    $dapProc = [System.Diagnostics.Process]::Start($dapPsi)
    $din = $dapProc.StandardInput.BaseStream
    $dout = $dapProc.StandardOutput.BaseStream

    Send-Frame $din @{ seq = 1; type = 'request'; command = 'initialize'; arguments = @{ adapterID = 'runesys' } }
    $dInit = Read-Frame $dout
    $dEvInit = Read-Frame $dout
    if (-not $dInit.success -or $dEvInit.event -ne 'initialized') { Fail 'DAP v2 initialize failed' }
    Pass 'DAP v2 initialize + initialized event'

    Send-Frame $din @{ seq = 2; type = 'request'; command = 'launch'; arguments = @{ program = $dapSrc } }
    $dLaunch = Read-Frame $dout
    if (-not $dLaunch.success) { Fail "DAP v2 launch failed: $($dLaunch | ConvertTo-Json -Compress)" }
    if (-not $dLaunch.body.hw_int3_hit) { Fail "DAP v2 INT3 breakpoint was not hit: $($dLaunch | ConvertTo-Json -Compress)" }
    if (-not $dLaunch.body.hw_single_step_hit) { Fail "DAP v2 hardware single-step was not hit: $($dLaunch | ConvertTo-Json -Compress)" }
    if (-not $dLaunch.body.dbghelp_loaded) { Fail "DAP v2 dbghelp.dll was not loaded: $($dLaunch | ConvertTo-Json -Compress)" }
    if ($dLaunch.body.entry_rip -eq '0x0' -or $dLaunch.body.single_step_rip -eq $dLaunch.body.entry_rip) {
        Fail "DAP v2 RIP did not advance across single-step: entry=$($dLaunch.body.entry_rip) step=$($dLaunch.body.single_step_rip)"
    }
    Pass "DAP v2 launch hits real INT3 + Trap Flag step + dbghelp (entry=$($dLaunch.body.entry_rip) -> step=$($dLaunch.body.single_step_rip))"

    Send-Frame $din @{ seq = 3; type = 'request'; command = 'setBreakpoints'; arguments = @{ source = @{ path = $dapSrc }; breakpoints = @(@{ line = 3 }) } }
    $dBp = Read-Frame $dout
    if (-not $dBp.success -or -not $dBp.body.breakpoints[0].verified) { Fail 'DAP v2 setBreakpoints failed' }
    Send-Frame $din @{ seq = 4; type = 'request'; command = 'configurationDone'; arguments = @{} }
    $dCd = Read-Frame $dout
    $dStop = Read-Frame $dout
    if (-not $dCd.success -or $dStop.event -ne 'stopped') { Fail 'DAP v2 configurationDone failed' }
    Pass 'DAP v2 setBreakpoints + stopped event'

    Send-Frame $din @{ seq = 5; type = 'request'; command = 'scopes'; arguments = @{ frameId = 1 } }
    $dScp = Read-Frame $dout
    if (-not $dScp.success -or $dScp.body.scopes.Count -ne 3) { Fail "Expected 3 DAP v2 scopes, got $($dScp.body.scopes.Count)" }
    Send-Frame $din @{ seq = 6; type = 'request'; command = 'variables'; arguments = @{ variablesReference = 3 } }
    $dReg = Read-Frame $dout
    $ripVar = $dReg.body.variables | Where-Object { $_.name -eq 'RIP' } | Select-Object -First 1
    $rspVar = $dReg.body.variables | Where-Object { $_.name -eq 'RSP' } | Select-Object -First 1
    $efVar = $dReg.body.variables | Where-Object { $_.name -eq 'EFlags' } | Select-Object -First 1
    if (-not $ripVar -or -not $rspVar -or -not $efVar -or $rspVar.value -eq '0x0') { Fail 'DAP v2 scope 3 missing live registers' }
    Pass "DAP v2 scope 3 live CPU registers (RIP=$($ripVar.value) RSP=$($rspVar.value) EFlags=$($efVar.value))"

    Send-Frame $din @{ seq = 7; type = 'request'; command = 'next'; arguments = @{ threadId = 1 } }
    $dNext = Read-Frame $dout
    $dStepEv = Read-Frame $dout
    if (-not $dNext.success -or $dStepEv.event -ne 'stopped' -or $dStepEv.body.reason -ne 'step') { Fail 'DAP v2 next step event failed' }
    Send-Frame $din @{ seq = 8; type = 'request'; command = 'stackTrace'; arguments = @{ threadId = 1 } }
    $dStk = Read-Frame $dout
    if (-not $dStk.success -or $dStk.body.stackFrames[0].instructionPointerReference -ne $dLaunch.body.single_step_rip) { Fail 'DAP v2 stackTrace RIP did not update after next' }
    Pass "DAP v2 next advances stackTrace RIP to $($dStk.body.stackFrames[0].instructionPointerReference)"

    Send-Frame $din @{ seq = 9; type = 'request'; command = 'continue'; arguments = @{ threadId = 1 } }
    $dCont = Read-Frame $dout
    $dExit = Read-Frame $dout
    $dTerm = Read-Frame $dout
    if (-not $dCont.success -or $dExit.event -ne 'exited' -or $dExit.body.exitCode -ne 42 -or $dTerm.event -ne 'terminated') { Fail 'DAP v2 continue/exit failed' }
    Send-Frame $din @{ seq = 10; type = 'request'; command = 'disconnect'; arguments = @{} }
    $dDisc = Read-Frame $dout
    $dapProc.WaitForExit(3000) | Out-Null
    if (-not $dapProc.HasExited) { $dapProc.Kill() }
    Remove-Item $dapSrc -Force -ErrorAction SilentlyContinue
    if (-not $dDisc.success) { Fail 'DAP v2 disconnect failed' }
    Pass 'DAP v2 continue (exited 42 + terminated) + disconnect'

    Write-Host "PASS p7_live_dap_opaque_async_cb: $passed checks passed"
} finally {
    Pop-Location
}
