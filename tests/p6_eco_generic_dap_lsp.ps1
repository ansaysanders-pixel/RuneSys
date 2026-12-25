# P6 verification suite:
# 1. Kernel L1654 expanded type inference (add/sub/mul/div/and/or/xor/load/const/etag/sget/ssize/mptr/mlen -> gcall(id,_,var))
# 2. Offline examples/rust_static_full_eco (rusqlite bundled + flate2 + base64 + hex + chrono + aes-gcm + auto_wrap v2: &mut self, generic monomorphization, String return)
# 3. Native zero-dependency LSP binary (build/rune_lsp_native.exe from tools/runec_lsp.rn)
# 4. Real DAP debug adapter session (tools/rune_dap.ps1: initialize/launch/setBreakpoints/configurationDone/threads/stackTrace/scopes/variables/continue/disconnect)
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
    Write-Host '=== P6 Suite: L1654 Inference + Full Eco (rusqlite/flate2/base64/hex/chrono/aes-gcm + auto_wrap v2) + Native LSP + DAP ==='

    # 1. Kernel P6 L1654 expanded type inference
    $infSrc = @"
r4 named cap[ffi]
struct[C:Box2:a:8,b:8]
const[K1=6]
enum[Tag:Zero=0,Five=5]
gfn[id:T] T:T ret(0) endgfn
:u
c1=lit[1]
c2=lit[2]
c4=lit[4]
c10=lit[10]
c16=lit[16]
v_add=add(c10,c4)
v_sub=sub(v_add,c2)
v_mul=mul(c2,c4)
v_const=const(K1)
v_etag=etag(Tag,Five)
v_sz=ssize(Box2)
cl=cell(c1)
v_ld=load(cl)
mb=mnew(v_sz)
msetlen(mb,v_sz)
v_len=mlen(mb)
mp=mptr(mb)
sset(Box2,a,mp,c4)
v_sg=sget(Box2,a,mp)
i1=gcall(id,_,v_add)
i2=gcall(id,_,v_sub)
i3=gcall(id,_,v_mul)
i4=gcall(id,_,v_const)
i5=gcall(id,_,v_etag)
i6=gcall(id,_,v_ld)
i7=gcall(id,_,v_sg)
i8=gcall(id,_,v_len)
i9=gcall(id,_,mp)
t1=add(i1,i2)
t2=add(t1,i3)
t3=add(t2,i4)
t4=add(t3,i5)
t5=add(t4,i6)
t6=add(t5,i7)
t7=add(t6,i8)
ok_p=lt(c1,i9)
mfree(mb)
ok_tot=eq(t7,lit[66])
z=lit[0]
c42=lit[42]
if(ok_p)
  if(ok_tot)
    ret(c42)
  else
    ret(c1)
  end
else
  ret(c2)
end
lit[0]
"@
    $infSrc = $infSrc -replace 'lit\[66\]','c66' -replace 't7=add\(t6,i8\)',"c66=lit[66]`nt7=add(t6,i8)"
    $infFile = Join-Path $env:TEMP 'p6_infer.rn'
    $infDef = Join-Path $env:TEMP 'p6_infer_def.exe'
    $infOpt = Join-Path $env:TEMP 'p6_infer_opt.exe'
    [IO.File]::WriteAllText($infFile, $infSrc, [Text.ASCIIEncoding]::new())
    & $Compiler build $infFile -o $infDef --allow-cap=ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'Kernel P6 inference build (default)' }
    Pass 'Kernel P6 L1654 expanded inference build (default)'
    & $infDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "Kernel P6 inference default exit=$LASTEXITCODE expected 42" }
    Pass 'Kernel P6 L1654 expanded inference exits 42 (default)'
    & $Compiler build $infFile --opt -o $infOpt --allow-cap=ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'Kernel P6 inference build (--opt)' }
    Pass 'Kernel P6 L1654 expanded inference build (--opt)'
    & $infOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "Kernel P6 inference opt exit=$LASTEXITCODE expected 42" }
    Pass 'Kernel P6 L1654 expanded inference exits 42 (--opt)'
    Remove-Item $infFile,$infDef,$infOpt -Force -ErrorAction SilentlyContinue

    # 2. Offline examples/rust_static_full_eco (def + --opt)
    $staticTool = Join-Path $repoRoot 'tools\rune_rust_static.ps1'
    $manifest = Join-Path $repoRoot 'examples\rust_static_full_eco\Rune.toml'
    $outDef = Join-Path $repoRoot 'build\rust_static_full_eco.exe'
    $outOpt = Join-Path $repoRoot 'build\rust_static_full_eco_opt.exe'
    $bindFile = Join-Path $repoRoot 'examples\rust_static_full_eco\deps\full_eco_rs.rn'

    $bDef = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outDef -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_full_eco def build failed: $bDef" }
    Pass 'Offline rust_static_full_eco build (default)'
    if ($bDef -notmatch 'single-pass-native-coff') { Fail "Missing single-pass-native-coff in: $bDef" }
    Pass 'rust_static_full_eco uses single-pass-native-coff'

    $bindTxt = [IO.File]::ReadAllText($bindFile)
    foreach ($sym in @('rs_sqlite_mem_sum','rs_gzip_roundtrip_len','rs_base64_encode','rs_hex_encode','rs_chrono_ymd_days','rs_aes256gcm_roundtrip_ok','rn_wrap_JobRecord_bump_weight','rn_wrap_scale_sum_u64','rn_wrap_format_tag')) {
        if (-not $bindTxt.Contains($sym)) { Fail "Missing binding '$sym' in $bindFile" }
    }
    Pass 'All 9 full_eco bindings generated (rusqlite+flate2+base64+hex+chrono+aes-gcm+auto_wrap v2)'

    & $outDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_full_eco (def) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_full_eco (default) exits 42'
    $impDef = Read-PeImports $outDef
    if ($impDef | Where-Object { $_ -like '*RUST*' -or $_ -like '*SQLITE*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in full_eco def: $($impDef -join ',')" }
    Pass 'rust_static_full_eco (default) has zero custom DLL imports'

    $bOpt = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outOpt -Opt -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_full_eco opt build failed: $bOpt" }
    Pass 'Offline rust_static_full_eco build (--opt)'
    & $outOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_full_eco (--opt) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_full_eco (--opt) exits 42'
    $impOpt = Read-PeImports $outOpt
    if ($impOpt | Where-Object { $_ -like '*RUST*' -or $_ -like '*SQLITE*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in full_eco opt: $($impOpt -join ',')" }
    Pass 'rust_static_full_eco (--opt) has zero custom DLL imports'

    # 3. Native zero-dependency LSP binary (build/rune_lsp_native.exe)
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    & $Compiler build tools/runec_lsp.rn -o $lspBin --allow-cap=ffi,io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $lspBin)) { Fail 'Failed to build build/rune_lsp_native.exe' }
    Pass "Native rune_lsp_native.exe builds ($((Get-Item $lspBin).Length) B)"
    $lspImp = Read-PeImports $lspBin
    if (($lspImp -join ',') -ne 'KERNEL32.DLL') { Fail "Expected KERNEL32.DLL only for rune_lsp_native.exe, got $($lspImp -join ',')" }
    Pass 'Native rune_lsp_native.exe imports KERNEL32.DLL only'

    $lspPsi = New-Object System.Diagnostics.ProcessStartInfo
    $lspPsi.FileName = $lspBin
    $lspPsi.WorkingDirectory = $repoRoot
    $lspPsi.UseShellExecute = $false
    $lspPsi.RedirectStandardInput = $true
    $lspPsi.RedirectStandardOutput = $true
    $lspPsi.RedirectStandardError = $true
    $lspProc = [System.Diagnostics.Process]::Start($lspPsi)
    Send-Frame $lspProc.StandardInput.BaseStream @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} }
    $lspInit = Read-Frame $lspProc.StandardOutput.BaseStream
    if (-not $lspInit.result.capabilities.hoverProvider -or -not $lspInit.result.capabilities.definitionProvider -or -not $lspInit.result.capabilities.documentSymbolProvider -or -not $lspInit.result.capabilities.completionProvider) {
        $lspProc.Kill()
        Fail "Native LSP missing capabilities: $($lspInit | ConvertTo-Json -Compress)"
    }
    Send-Frame $lspProc.StandardInput.BaseStream @{ jsonrpc = '2.0'; id = 2; method = 'shutdown'; params = $null }
    $null = Read-Frame $lspProc.StandardOutput.BaseStream
    Send-Frame $lspProc.StandardInput.BaseStream @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    $lspProc.WaitForExit(3000) | Out-Null
    if (-not $lspProc.HasExited) { $lspProc.Kill() }
    Pass 'Native rune_lsp_native.exe answers initialize over stdio JSON-RPC'

    # 4. Real DAP debug adapter session (tools/rune_dap.ps1)
    $dapSrc = Join-Path $env:TEMP 'p6_dap_target.rn'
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
    if (-not $dInit.success -or $dEvInit.event -ne 'initialized') { Fail 'DAP initialize failed' }
    Pass 'DAP initialize + initialized event'

    Send-Frame $din @{ seq = 2; type = 'request'; command = 'launch'; arguments = @{ program = $dapSrc } }
    $dLaunch = Read-Frame $dout
    if (-not $dLaunch.success -or $dLaunch.body.codeview_sig -ne 'RSDS' -or -not $dLaunch.body.msf_valid) {
        Fail "DAP launch failed: $($dLaunch | ConvertTo-Json -Compress)"
    }
    Pass "DAP launch compiles --debug + verifies RSDS/MSF7.00 (guid=$($dLaunch.body.pdb_guid))"

    Send-Frame $din @{ seq = 3; type = 'request'; command = 'setBreakpoints'; arguments = @{ source = @{ path = $dapSrc }; breakpoints = @(@{ line = 3 }) } }
    $dBp = Read-Frame $dout
    if (-not $dBp.success -or -not $dBp.body.breakpoints[0].verified) { Fail 'DAP setBreakpoints failed' }
    Pass 'DAP setBreakpoints verifies line 3'

    Send-Frame $din @{ seq = 4; type = 'request'; command = 'configurationDone'; arguments = @{} }
    $dCd = Read-Frame $dout
    $dStop = Read-Frame $dout
    if (-not $dCd.success -or $dStop.event -ne 'stopped' -or $dStop.body.reason -ne 'breakpoint') { Fail 'DAP configurationDone stopped event failed' }
    Pass 'DAP configurationDone emits stopped (breakpoint)'

    Send-Frame $din @{ seq = 5; type = 'request'; command = 'threads'; arguments = @{} }
    $dThr = Read-Frame $dout
    if (-not $dThr.success -or $dThr.body.threads[0].id -ne 1) { Fail 'DAP threads failed' }
    Send-Frame $din @{ seq = 6; type = 'request'; command = 'stackTrace'; arguments = @{ threadId = 1 } }
    $dStk = Read-Frame $dout
    if (-not $dStk.success -or $dStk.body.stackFrames[0].name -ne 'rn_main' -or $dStk.body.stackFrames[0].line -ne 3) { Fail 'DAP stackTrace failed' }
    Pass 'DAP threads + stackTrace (rn_main line 3)'

    Send-Frame $din @{ seq = 7; type = 'request'; command = 'scopes'; arguments = @{ frameId = 1 } }
    $dScp = Read-Frame $dout
    if (-not $dScp.success -or $dScp.body.scopes.Count -lt 2) { Fail 'DAP scopes failed' }
    Send-Frame $din @{ seq = 8; type = 'request'; command = 'variables'; arguments = @{ variablesReference = 1 } }
    $dVar1 = Read-Frame $dout
    $ansVar = $dVar1.body.variables | Where-Object { $_.name -eq 'ANSWER' } | Select-Object -First 1
    if (-not $ansVar -or $ansVar.value -ne '42') { Fail 'DAP variables scope 1 missing ANSWER=42' }
    Send-Frame $din @{ seq = 9; type = 'request'; command = 'variables'; arguments = @{ variablesReference = 2 } }
    $dVar2 = Read-Frame $dout
    $ecVar = $dVar2.body.variables | Where-Object { $_.name -eq 'exit_code' } | Select-Object -First 1
    $guidVar = $dVar2.body.variables | Where-Object { $_.name -eq 'pdb_guid' } | Select-Object -First 1
    if (-not $ecVar -or $ecVar.value -ne '42' -or -not $guidVar -or -not $guidVar.value) { Fail 'DAP variables scope 2 missing pdb_guid/exit_code=42' }
    Pass 'DAP scopes + variables (ANSWER=42 + pdb_guid + exit_code=42)'

    Send-Frame $din @{ seq = 10; type = 'request'; command = 'continue'; arguments = @{ threadId = 1 } }
    $dCont = Read-Frame $dout
    $dExit = Read-Frame $dout
    $dTerm = Read-Frame $dout
    if (-not $dCont.success -or $dExit.event -ne 'exited' -or $dExit.body.exitCode -ne 42 -or $dTerm.event -ne 'terminated') { Fail 'DAP continue/exit/terminated failed' }
    Send-Frame $din @{ seq = 11; type = 'request'; command = 'disconnect'; arguments = @{} }
    $dDisc = Read-Frame $dout
    $dapProc.WaitForExit(3000) | Out-Null
    if (-not $dapProc.HasExited) { $dapProc.Kill() }
    Remove-Item $dapSrc -Force -ErrorAction SilentlyContinue
    if (-not $dDisc.success) { Fail 'DAP disconnect failed' }
    Pass 'DAP continue (exited 42 + terminated) + disconnect'

    Write-Host "PASS p6_eco_generic_dap_lsp: $passed checks passed"
} finally {
    Pop-Location
}
