# P9 verification suite:
# 1. Native zero-dependency build/rune_lsp_native.exe 10 providers (adds documentFormattingProvider + renameProvider + handlers)
# 2. Offline examples/rust_static_lifetimes_closures (url/bytes/anyhow/tempfile/image/num-complex + auto_wrap v5: explicit lifetimes, &str return, Result<String,E>, Box<dyn Fn(u64)->u64> capturing closure)
# 3. Dual live Win32 INT3 breakpoints in DAP v4 (entry + callee helper entry capturing live Win64 RCX=21!)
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
    Write-Host '=== P9 Suite: 10-Provider Native LSP + Lifetimes/Capturing Closures/6 Presets + Dual-INT3 DAP v4 ==='

    # 1. Native zero-dependency 10-provider LSP
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    $lspImp = Read-PeImports $lspBin
    if (($lspImp -join ',') -ne 'KERNEL32.DLL') { Fail "Expected KERNEL32.DLL only, got $($lspImp -join ',')" }
    Pass "Native rune_lsp_native.exe imports KERNEL32.DLL only ($((Get-Item $lspBin).Length) B)"

    $lspPsi = New-Object System.Diagnostics.ProcessStartInfo
    $lspPsi.FileName = $lspBin
    $lspPsi.WorkingDirectory = $repoRoot
    $lspPsi.UseShellExecute = $false
    $lspPsi.RedirectStandardInput = $true
    $lspPsi.RedirectStandardOutput = $true
    $lspPsi.RedirectStandardError = $true
    $lp = [System.Diagnostics.Process]::Start($lspPsi)
    $lin = $lp.StandardInput.BaseStream
    $lout = $lp.StandardOutput.BaseStream

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} }
    $rInit = Read-Frame $lout
    $caps = $rInit.result.capabilities
    foreach ($p in @('hoverProvider','definitionProvider','referencesProvider','documentSymbolProvider','workspaceSymbolProvider','completionProvider','signatureHelpProvider','codeActionProvider','documentFormattingProvider','renameProvider')) {
        if (-not $caps.$p) { $lp.Kill(); Fail "Native LSP missing capability '$p'" }
    }
    Pass 'Native LSP advertises all 10 providers over stdio JSON-RPC'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/formatting'; params = @{ textDocument = @{ uri = 'file:///p9.rn' } } }
    $rFmt = Read-Frame $lout
    if ($rFmt.id -ne 2 -or -not ($rFmt.PSObject.Properties.Name -contains 'result')) { $lp.Kill(); Fail 'Native LSP formatting invalid' }
    Pass 'Native LSP textDocument/formatting returns result array'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/rename'; params = @{ textDocument = @{ uri = 'file:///p9.rn' }; newName = 'x' } }
    $rRen = Read-Frame $lout
    if ($rRen.id -ne 3 -or -not $rRen.result.PSObject.Properties.Name.Contains('changes')) { $lp.Kill(); Fail "Native LSP rename invalid: $($rRen | ConvertTo-Json -Compress)" }
    Pass 'Native LSP textDocument/rename returns WorkspaceEdit'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 4; method = 'shutdown'; params = $null }
    $null = Read-Frame $lout
    Send-Frame $lin @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    $lp.WaitForExit(3000) | Out-Null
    if (-not $lp.HasExited) { $lp.Kill() }
    Pass 'Native LSP clean shutdown + exit'

    # 2. Offline examples/rust_static_lifetimes_closures (def + --opt)
    $staticTool = Join-Path $repoRoot 'tools\rune_rust_static.ps1'
    $manifest = Join-Path $repoRoot 'examples\rust_static_lifetimes_closures\Rune.toml'
    $outDef = Join-Path $repoRoot 'build\rust_static_lifetimes_closures.exe'
    $outOpt = Join-Path $repoRoot 'build\rust_static_lifetimes_closures_opt.exe'
    $bindFile = Join-Path $repoRoot 'examples\rust_static_lifetimes_closures\deps\life_clos_rs.rn'

    $bDef = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outDef -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_lifetimes_closures def build failed: $bDef" }
    Pass 'Offline rust_static_lifetimes_closures build (default)'
    if ($bDef -notmatch 'single-pass-native-coff') { Fail "Missing single-pass-native-coff: $bDef" }
    Pass 'rust_static_lifetimes_closures uses single-pass-native-coff'

    $bindTxt = [IO.File]::ReadAllText($bindFile)
    foreach ($sym in @('rs_url_port_or_default','rs_bytes_put_get_u64','rs_anyhow_checked_div','rs_tempfile_roundtrip_len','rs_image_rgb_pixel_sum','rs_complex_norm_sqr','rn_wrap_slice_head','rn_wrap_checked_label','rn_wrap_make_adder','rn_wrap_fn1_call','rn_wrap_fn1_free')) {
        if (-not $bindTxt.Contains($sym)) { Fail "Missing binding '$sym' in $bindFile" }
    }
    Pass 'All 11 life_clos bindings generated (6 presets + lifetime &str + Result<String> + capturing closure)'

    & $outDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_lifetimes_closures (def) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_lifetimes_closures (default) exits 42'
    $impDef = Read-PeImports $outDef
    if ($impDef | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in life_clos def: $($impDef -join ',')" }
    Pass 'rust_static_lifetimes_closures (default) has zero custom DLL imports'

    $bOpt = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outOpt -Opt -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_lifetimes_closures opt build failed: $bOpt" }
    Pass 'Offline rust_static_lifetimes_closures build (--opt)'
    & $outOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_lifetimes_closures (--opt) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_lifetimes_closures (--opt) exits 42'
    $impOpt = Read-PeImports $outOpt
    if ($impOpt | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in life_clos opt: $($impOpt -join ',')" }
    Pass 'rust_static_lifetimes_closures (--opt) has zero custom DLL imports'

    # 3. Dual live INT3 breakpoints in DAP v4 (entry + callee helper with live Win64 RCX=21)
    $dapSrc = Join-Path $env:TEMP 'p9_dap_dual_bp.rn'
    [IO.File]::WriteAllText($dapSrc, "r4 named`nu:u add(0,0)`n:u`na=lit[21]`ncall(0,a)`n", [Text.ASCIIEncoding]::new())
    $dapPsi = New-Object System.Diagnostics.ProcessStartInfo
    $dapPsi.FileName = 'powershell.exe'
    $dapPsi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$repoRoot\tools\rune_dap.ps1`""
    $dapPsi.WorkingDirectory = $repoRoot
    $dapPsi.UseShellExecute = $false
    $dapPsi.RedirectStandardInput = $true
    $dapPsi.RedirectStandardOutput = $true
    $dapPsi.RedirectStandardError = $true
    $dp = [System.Diagnostics.Process]::Start($dapPsi)
    $din = $dp.StandardInput.BaseStream
    $dout = $dp.StandardOutput.BaseStream

    Send-Frame $din @{ seq = 1; type = 'request'; command = 'initialize'; arguments = @{ adapterID = 'runesys' } }
    $null = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 2; type = 'request'; command = 'launch'; arguments = @{ program = $dapSrc } }
    $dLaunch = Read-Frame $dout
    if (-not $dLaunch.success) { Fail "DAP v4 launch failed: $($dLaunch | ConvertTo-Json -Compress)" }
    if (-not $dLaunch.body.hw_int3_hit -or -not $dLaunch.body.hw_callee_bp_hit) { Fail "DAP v4 dual INT3 not both hit: $($dLaunch | ConvertTo-Json -Compress)" }
    if ($dLaunch.body.callee_rip -eq $dLaunch.body.entry_rip -or $dLaunch.body.callee_rip -eq '0x0') { Fail 'DAP v4 callee_rip invalid' }
    if ($dLaunch.body.callee_rcx -ne 21) { Fail "DAP v4 expected live callee_rcx=21, got $($dLaunch.body.callee_rcx)" }
    Pass "DAP v4 dual INT3 hit (entry=$($dLaunch.body.entry_rip), callee=$($dLaunch.body.callee_rip), live RCX=$($dLaunch.body.callee_rcx))"

    Send-Frame $din @{ seq = 3; type = 'request'; command = 'setBreakpoints'; arguments = @{ source = @{ path = $dapSrc }; breakpoints = @(@{ line = 5 }, @{ line = 2 }) } }
    $dBp = Read-Frame $dout
    if (-not $dBp.success -or $dBp.body.breakpoints.Count -ne 2 -or -not $dBp.body.breakpoints[0].instructionReference -or -not $dBp.body.breakpoints[1].instructionReference) {
        Fail "DAP v4 setBreakpoints missing instructionReference: $($dBp | ConvertTo-Json -Compress)"
    }
    Pass "DAP v4 setBreakpoints binds 2 live addresses ($($dBp.body.breakpoints[0].instructionReference), $($dBp.body.breakpoints[1].instructionReference))"

    Send-Frame $din @{ seq = 4; type = 'request'; command = 'evaluate'; arguments = @{ expression = 'callee_RCX' } }
    $evRcx = Read-Frame $dout
    if ($evRcx.body.result -ne '21') { Fail "DAP v4 evaluate callee_RCX expected 21 got $($evRcx.body.result)" }
    Pass 'DAP v4 evaluate callee_RCX returns 21'

    Send-Frame $din @{ seq = 5; type = 'request'; command = 'configurationDone'; arguments = @{} }
    $null = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 6; type = 'request'; command = 'continue'; arguments = @{ threadId = 1 } }
    $null = Read-Frame $dout; $dEx = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 7; type = 'request'; command = 'disconnect'; arguments = @{} }
    $dDisc = Read-Frame $dout
    $dp.WaitForExit(3000) | Out-Null
    if (-not $dp.HasExited) { $dp.Kill() }
    Remove-Item $dapSrc -Force -ErrorAction SilentlyContinue
    if ($dEx.body.exitCode -ne 42 -or -not $dDisc.success) { Fail "DAP v4 exit/disconnect failed: exit=$($dEx.body.exitCode)" }
    Pass 'DAP v4 continue (exitCode=42) + disconnect'

    Write-Host "PASS p9_lifetimes_closures_10lsp_dap4: $passed checks passed"
} finally {
    Pop-Location
}
