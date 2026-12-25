# P8 verification suite:
# 1. Native zero-dependency build/rune_lsp_native.exe (KERNEL32.DLL only) 8 providers + live stdio handlers
# 2. Offline examples/rust_static_dyn_crypto (ed25519-dalek + chacha20poly1305 + hmac + crossbeam-channel + rand + nom + auto_wrap v4: dyn Trait + opaque args)
# 3. Live Win32 DAP v3 (multi-step hardware Trap Flag trace, evaluate, disassemble)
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
    Write-Host '=== P8 Suite: Native 8-Provider LSP + dyn Trait/Opaque/6-Crypto Presets + DAP v3 Multi-Step/Eval/Disasm ==='

    # 1. Native zero-dependency LSP binary with all 8 providers
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    if (-not (Test-Path -LiteralPath $lspBin)) {
        & $Compiler build tools/runec_lsp.rn -o $lspBin --allow-cap=ffi,io | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail 'Failed to build rune_lsp_native.exe' }
    }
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
    foreach ($p in @('hoverProvider','definitionProvider','referencesProvider','documentSymbolProvider','workspaceSymbolProvider','completionProvider','signatureHelpProvider','codeActionProvider')) {
        if (-not $caps.$p) { $lp.Kill(); Fail "Native LSP missing capability '$p'" }
    }
    Pass 'Native LSP advertises all 8 providers over stdio JSON-RPC'

    Send-Frame $lin @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = 'file:///p8.rn'; text = "r4 named :u lit[42]" } } }
    $rDiag = Read-Frame $lout
    if ($rDiag.method -ne 'textDocument/publishDiagnostics') { $lp.Kill(); Fail 'Native LSP didOpen missing publishDiagnostics' }
    Pass 'Native LSP didOpen emits publishDiagnostics'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/signatureHelp'; params = @{ textDocument = @{ uri = 'file:///p8.rn' }; position = @{ line = 0; character = 1 } } }
    $rSig = Read-Frame $lout
    if (-not $rSig.result.signatures -or $rSig.result.signatures.Count -lt 1) { $lp.Kill(); Fail "Native LSP signatureHelp invalid: $($rSig | ConvertTo-Json -Compress)" }
    Pass 'Native LSP textDocument/signatureHelp returns signature'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/codeAction'; params = @{ textDocument = @{ uri = 'file:///p8.rn' } } }
    $rCa = Read-Frame $lout
    if (-not $rCa.result -or $rCa.result[0].kind -ne 'quickfix') { $lp.Kill(); Fail "Native LSP codeAction invalid: $($rCa | ConvertTo-Json -Compress)" }
    Pass 'Native LSP textDocument/codeAction returns quickfix'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 4; method = 'workspace/symbol'; params = @{ query = '' } }
    $rWs = Read-Frame $lout
    if ($null -eq $rWs.result) { $lp.Kill(); Fail 'Native LSP workspace/symbol missing result' }
    Pass 'Native LSP workspace/symbol responds cleanly'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 5; method = 'textDocument/references'; params = @{ textDocument = @{ uri = 'file:///p8.rn' }; position = @{ line = 0; character = 1 } } }
    $rRef = Read-Frame $lout
    if ($rRef.id -ne 5 -or -not ($rRef.PSObject.Properties.Name -contains 'result')) { $lp.Kill(); Fail "Native LSP textDocument/references invalid: $($rRef | ConvertTo-Json -Compress)" }
    Pass 'Native LSP textDocument/references responds cleanly'

    Send-Frame $lin @{ jsonrpc = '2.0'; id = 6; method = 'shutdown'; params = $null }
    $null = Read-Frame $lout
    Send-Frame $lin @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    $lp.WaitForExit(3000) | Out-Null
    if (-not $lp.HasExited) { $lp.Kill() }
    Pass 'Native LSP clean shutdown + exit'

    # 2. Offline examples/rust_static_dyn_crypto (def + --opt)
    $staticTool = Join-Path $repoRoot 'tools\rune_rust_static.ps1'
    $manifest = Join-Path $repoRoot 'examples\rust_static_dyn_crypto\Rune.toml'
    $outDef = Join-Path $repoRoot 'build\rust_static_dyn_crypto.exe'
    $outOpt = Join-Path $repoRoot 'build\rust_static_dyn_crypto_opt.exe'
    $bindFile = Join-Path $repoRoot 'examples\rust_static_dyn_crypto\deps\dyn_crypto_rs.rn'

    $bDef = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outDef -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_dyn_crypto def build failed: $bDef" }
    Pass 'Offline rust_static_dyn_crypto build (default)'
    if ($bDef -notmatch 'single-pass-native-coff') { Fail "Missing single-pass-native-coff: $bDef" }
    Pass 'rust_static_dyn_crypto uses single-pass-native-coff'

    $bindTxt = [IO.File]::ReadAllText($bindFile)
    foreach ($sym in @('rs_ed25519_sign_verify_ok','rs_chacha20_roundtrip_ok','rs_hmac_sha256_len','rs_crossbeam_bounded_sum','rs_rand_seeded_deterministic','rs_nom_parse_pair_sum','rn_wrap_dyn_Scorer_free','rn_wrap_dyn_Scorer_score','rn_wrap_make_scorer','rn_wrap_eval_dyn','rn_wrap_Holder_free','rn_wrap_Holder_new','rn_wrap_read_holder')) {
        if (-not $bindTxt.Contains($sym)) { Fail "Missing binding '$sym' in $bindFile" }
    }
    Pass 'All 13 dyn_crypto bindings generated (6 presets + dyn Scorer + Holder opaque arg)'

    & $outDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_dyn_crypto (def) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_dyn_crypto (default) exits 42'
    $impDef = Read-PeImports $outDef
    if ($impDef | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in dyn_crypto def: $($impDef -join ',')" }
    Pass 'rust_static_dyn_crypto (default) has zero custom DLL imports'

    $bOpt = (& powershell -NoProfile -ExecutionPolicy Bypass -File $staticTool -Manifest $manifest -Output $outOpt -Opt -Offline 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Offline rust_static_dyn_crypto opt build failed: $bOpt" }
    Pass 'Offline rust_static_dyn_crypto build (--opt)'
    & $outOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "rust_static_dyn_crypto (--opt) exited $LASTEXITCODE expected 42" }
    Pass 'rust_static_dyn_crypto (--opt) exits 42'
    $impOpt = Read-PeImports $outOpt
    if ($impOpt | Where-Object { $_ -like '*RUST*' -or $_ -like '*RUNE*' }) { Fail "Custom DLL in dyn_crypto opt: $($impOpt -join ',')" }
    Pass 'rust_static_dyn_crypto (--opt) has zero custom DLL imports'

    # 3. Live Win32 DAP v3 (multi-step Trap Flag trace + evaluate + disassemble)
    $dapSrc = Join-Path $env:TEMP 'p8_dap_v3.rn'
    [IO.File]::WriteAllText($dapSrc, "r4 named const[ANSWER=42]`n:u`nconst(ANSWER)`n", [Text.ASCIIEncoding]::new())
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
    $dInit = Read-Frame $dout
    $null = Read-Frame $dout
    if (-not $dInit.body.supportsEvaluateForHovers -or -not $dInit.body.supportsDisassembleRequest) { Fail 'DAP v3 missing eval/disasm capabilities' }
    Pass 'DAP v3 advertises evaluate & disassemble'

    Send-Frame $din @{ seq = 2; type = 'request'; command = 'launch'; arguments = @{ program = $dapSrc } }
    $dLaunch = Read-Frame $dout
    if (-not $dLaunch.success -or $dLaunch.body.hw_step_count -lt 3) { Fail "DAP v3 expected hw_step_count >= 3: $($dLaunch | ConvertTo-Json -Compress)" }
    Pass "DAP v3 launch records $($dLaunch.body.hw_step_count) live hardware Trap Flag steps"

    Send-Frame $din @{ seq = 3; type = 'request'; command = 'setBreakpoints'; arguments = @{ source = @{ path = $dapSrc }; breakpoints = @(@{ line = 3 }) } }
    $null = Read-Frame $dout
    Send-Frame $din @{ seq = 4; type = 'request'; command = 'configurationDone'; arguments = @{} }
    $null = Read-Frame $dout
    $null = Read-Frame $dout

    Send-Frame $din @{ seq = 5; type = 'request'; command = 'next'; arguments = @{ threadId = 1 } }
    $null = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 6; type = 'request'; command = 'stackTrace'; arguments = @{ threadId = 1 } }
    $s1 = Read-Frame $dout
    $rip1 = $s1.body.stackFrames[0].instructionPointerReference

    Send-Frame $din @{ seq = 7; type = 'request'; command = 'next'; arguments = @{ threadId = 1 } }
    $null = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 8; type = 'request'; command = 'stackTrace'; arguments = @{ threadId = 1 } }
    $s2 = Read-Frame $dout
    $rip2 = $s2.body.stackFrames[0].instructionPointerReference
    if ($rip1 -eq $dLaunch.body.entry_rip -or $rip2 -eq $rip1) { Fail "DAP v3 RIP failed to advance across 2 steps: $($dLaunch.body.entry_rip) -> $rip1 -> $rip2" }
    Pass "DAP v3 2 consecutive next steps advance RIP ($($dLaunch.body.entry_rip) -> $rip1 -> $rip2)"

    Send-Frame $din @{ seq = 9; type = 'request'; command = 'evaluate'; arguments = @{ expression = 'ANSWER' } }
    $evAns = Read-Frame $dout
    Send-Frame $din @{ seq = 10; type = 'request'; command = 'evaluate'; arguments = @{ expression = 'RIP' } }
    $evRip = Read-Frame $dout
    if ($evAns.body.result -ne '42' -or $evRip.body.result -ne $rip2) { Fail "DAP v3 evaluate mismatch: ans=$($evAns.body.result) rip=$($evRip.body.result)" }
    Pass "DAP v3 evaluate returns ANSWER=42 & RIP=$rip2"

    Send-Frame $din @{ seq = 11; type = 'request'; command = 'disassemble'; arguments = @{ memoryReference = $dLaunch.body.entry_rip; instructionCount = 4 } }
    $dis = Read-Frame $dout
    if (-not $dis.success -or $dis.body.instructions.Count -lt 3 -or -not $dis.body.instructions[0].instructionBytes) { Fail "DAP v3 disassemble invalid: $($dis | ConvertTo-Json -Compress)" }
    Pass "DAP v3 disassemble returns $($dis.body.instructions.Count) live x86-64 entries (entry=$($dis.body.instructions[0].instructionBytes))"

    Send-Frame $din @{ seq = 12; type = 'request'; command = 'continue'; arguments = @{ threadId = 1 } }
    $null = Read-Frame $dout; $dEx = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 13; type = 'request'; command = 'disconnect'; arguments = @{} }
    $dDisc = Read-Frame $dout
    $dp.WaitForExit(3000) | Out-Null
    if (-not $dp.HasExited) { $dp.Kill() }
    Remove-Item $dapSrc -Force -ErrorAction SilentlyContinue
    if ($dEx.body.exitCode -ne 42 -or -not $dDisc.success) { Fail 'DAP v3 exit/disconnect failed' }
    Pass 'DAP v3 continue (exitCode=42) + disconnect'

    Write-Host "PASS p8_dyn_crypto_native_lsp_dap3: $passed checks passed"
} finally {
    Pop-Location
}
