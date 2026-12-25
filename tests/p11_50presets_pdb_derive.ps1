# P11 verification suite:
# 1. Native runec.exe lsp & zero-dep build/rune_lsp_native.exe 14 providers
#    (adds typeDefinitionProvider + semanticTokensProvider + handlers)
# 2. Native MSF 7.00 PDB C13 decoder v2 (stream_count, source_file, S_GPROC32 functions, C13 lines)
#    + DAP v5 (pdb_symbol_count, pdb_line_count, pdb_source_file, pdbSymbol, pdbLine)
# 3. Pure zero-dep native derive & build-config host (build/rune_derive_build.exe, KERNEL32.DLL only)
#    expanding examples/native_derive_build/input.rn -> standalone exe exit=42
# 4. tools/rune_cargo.ps1 (presets==50, info, test -Offline def + -Opt)
#    on examples/rust_static_50_slices (10 new presets + auto_wrap v7, exit=42, zero custom DLLs)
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

function Test-Lsp14([string]$ExePath, [string]$Label, [bool]$BatchMode = $false) {
    $frames = @(
        @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} },
        @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/typeDefinition'; params = @{ textDocument = @{ uri = 'file:///p11.rn' }; position = @{ line = 0; character = 0 } } },
        @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/semanticTokens/full'; params = @{ textDocument = @{ uri = 'file:///p11.rn' } } },
        @{ jsonrpc = '2.0'; id = 4; method = 'shutdown'; params = $null },
        @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    )
    if ($BatchMode) {
        $inTmp = Join-Path $repoRoot 'build\p11_lsp_in.tmp'
        $ms = New-Object System.IO.MemoryStream
        foreach ($f in $frames) { Send-Frame $ms $f }
        [IO.File]::WriteAllBytes($inTmp, $ms.ToArray())
        $psiB = New-Object System.Diagnostics.ProcessStartInfo
        $psiB.FileName = $ExePath
        $psiB.Arguments = "lsp `"$inTmp`""
        $psiB.WorkingDirectory = $repoRoot
        $psiB.UseShellExecute = $false
        $psiB.RedirectStandardOutput = $true
        $psiB.RedirectStandardError = $true
        $procB = [System.Diagnostics.Process]::Start($psiB)
        $msOut = New-Object System.IO.MemoryStream
        $procB.StandardOutput.BaseStream.CopyTo($msOut)
        $procB.WaitForExit(5000) | Out-Null
        if ($procB.ExitCode -ne 0) { Fail "$Label failed (exit=$($procB.ExitCode))" }
        $msOut.Position = 0
        $rInit = Read-Frame $msOut
        $rTDef = Read-Frame $msOut
        $rSem  = Read-Frame $msOut
        Remove-Item -LiteralPath $inTmp -Force -ErrorAction SilentlyContinue
    } else {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $ExePath
        $psi.WorkingDirectory = $repoRoot
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $lin = $proc.StandardInput.BaseStream
        $lout = $proc.StandardOutput.BaseStream
        Send-Frame $lin $frames[0]; $rInit = Read-Frame $lout
        Send-Frame $lin $frames[1]; $rTDef = Read-Frame $lout
        Send-Frame $lin $frames[2]; $rSem  = Read-Frame $lout
        Send-Frame $lin $frames[3]; $null = Read-Frame $lout
        Send-Frame $lin $frames[4]
        $proc.WaitForExit(3000) | Out-Null
        if (-not $proc.HasExited) { $proc.Kill() }
    }
    $caps = $rInit.result.capabilities
    foreach ($p in @('hoverProvider','definitionProvider','referencesProvider','documentSymbolProvider','workspaceSymbolProvider','completionProvider','signatureHelpProvider','codeActionProvider','documentFormattingProvider','renameProvider','foldingRangeProvider','inlayHintProvider','typeDefinitionProvider','semanticTokensProvider')) {
        if (-not $caps.$p) { Fail "$Label missing capability '$p'" }
    }
    Pass "$Label advertises all 14 providers"
    if ($rTDef.id -ne 2 -or $rTDef.result.uri -ne 'file:///module.rn') { Fail "$Label typeDefinition invalid" }
    Pass "$Label textDocument/typeDefinition returns location"
    if ($rSem.id -ne 3 -or $rSem.result.data.Count -ne 5) { Fail "$Label semanticTokens/full invalid" }
    Pass "$Label textDocument/semanticTokens/full returns token data"
}

try {
    Write-Host '=== P11 Suite: 14-Provider LSP + PDB C13/DAP v5 + Zero-Dep Derive Host + 50 Presets + auto_wrap v7 ==='

    # 1. 14-provider native LSP (runec.exe + zero-dep rune_lsp_native.exe)
    $runecAbs = (Resolve-Path -LiteralPath $Compiler).Path
    Test-Lsp14 -ExePath $runecAbs -Label 'runec.exe lsp' -BatchMode $true
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    if ((Read-PeImports $lspBin) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_lsp_native.exe must import KERNEL32.DLL only' }
    Pass "Native rune_lsp_native.exe imports KERNEL32.DLL only ($((Get-Item $lspBin).Length) B)"
    Test-Lsp14 -ExePath $lspBin -Label 'rune_lsp_native.exe' -BatchMode $false

    # 2. Native PDB C13 decoder v2 + DAP v5
    $pdbExe = Join-Path $repoRoot 'build\p11_pdb_suite.exe'
    $null = & $Compiler build 'examples\p6_bits.rn' -o $pdbExe --debug
    if ($LASTEXITCODE -ne 0) { Fail 'build p6_bits --debug failed' }
    $pdbJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File 'tools\rune_pdb_inspect.ps1' -Exe $pdbExe 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_pdb_inspect failed: $pdbJson" }
    $pdbObj = $pdbJson.Trim() | ConvertFrom-Json
    if (-not $pdbObj.ok -or $pdbObj.symbol_count -lt 1 -or $pdbObj.line_count -lt 1 -or $pdbObj.source_file -ne 'module.rn' -or $pdbObj.functions[0].name -ne 'fn_0') {
        Fail "PDB C13 decode invalid: $pdbJson"
    }
    Pass "PDB C13 decoder v2 decoded streams=$($pdbObj.stream_count) syms=$($pdbObj.symbol_count) lines=$($pdbObj.line_count) fn=$($pdbObj.functions[0].name)"
    Remove-Item -LiteralPath $pdbExe, "$pdbExe.pdb" -Force -ErrorAction SilentlyContinue

    # DAP v5 check on examples/p6_bits.rn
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
    Send-Frame $din @{ seq = 1; type = 'request'; command = 'initialize'; arguments = @{} }
    $null = Read-Frame $dout; $null = Read-Frame $dout
    Send-Frame $din @{ seq = 2; type = 'request'; command = 'launch'; arguments = @{ program = (Join-Path $repoRoot 'examples\p6_bits.rn') } }
    $dl = Read-Frame $dout
    if (-not $dl.success -or $dl.body.pdb_symbol_count -lt 1 -or $dl.body.pdb_line_count -lt 1 -or $dl.body.pdb_source_file -ne 'module.rn') {
        $dp.Kill(); Fail "DAP v5 launch PDB fields invalid: $($dl | ConvertTo-Json -Compress)"
    }
    Pass "DAP v5 launch exposes PDB symbols=$($dl.body.pdb_symbol_count) lines=$($dl.body.pdb_line_count) src=$($dl.body.pdb_source_file)"
    Send-Frame $din @{ seq = 3; type = 'request'; command = 'stackTrace'; arguments = @{ threadId = 1 } }
    $dst = Read-Frame $dout
    if ($dst.body.stackFrames[0].pdbSymbol -ne 'fn_0' -or $dst.body.stackFrames[0].pdbLine -lt 1) {
        $dp.Kill(); Fail "DAP v5 stackTrace PDB fields invalid: $($dst | ConvertTo-Json -Compress)"
    }
    Pass "DAP v5 stackTrace exposes pdbSymbol=$($dst.body.stackFrames[0].pdbSymbol) pdbLine=$($dst.body.stackFrames[0].pdbLine)"
    Send-Frame $din @{ seq = 4; type = 'request'; command = 'disconnect'; arguments = @{} }
    $null = Read-Frame $dout
    $dp.WaitForExit(3000) | Out-Null
    if (-not $dp.HasExited) { $dp.Kill() }

    # 3. Pure zero-dep native derive & build-config host
    $deriveExe = Join-Path $repoRoot 'build\rune_derive_build.exe'
    $null = & $Compiler build 'tools\rune_derive_build.rn' -o $deriveExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_derive_build.rn build failed' }
    if ((Read-PeImports $deriveExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_derive_build.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_derive_build.exe imports KERNEL32.DLL only ($((Get-Item $deriveExe).Length) B)"
    $derRn = Join-Path $repoRoot 'build\p11_suite_derived.rn'
    $derApp = Join-Path $repoRoot 'build\p11_suite_derived.exe'
    & $deriveExe 'examples\native_derive_build\input.rn' $derRn
    if ($LASTEXITCODE -ne 0) { Fail 'rune_derive_build.exe execution failed' }
    $null = & $Compiler build $derRn -o $derApp --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'derived app build failed' }
    if ((Read-PeImports $derApp) -join ',' -ne 'KERNEL32.DLL') { Fail 'derived app must import KERNEL32.DLL only' }
    & $derApp | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "derived app exit=$LASTEXITCODE, expected 42" }
    Pass "Zero-dep derived app built & ran with exit=42 ($((Get-Item $derApp).Length) B, KERNEL32.DLL only)"

    # 4. tools/rune_cargo.ps1 (presets==50, info, test -Offline def + -Opt)
    $cli = Join-Path $repoRoot 'tools\rune_cargo.ps1'
    $preRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli presets 2>&1) -join "`n"
    $pre = $preRaw.Trim() | ConvertFrom-Json
    if (-not $pre.ok -or $pre.count -lt 50) { Fail "Expected >=50 presets, got $($pre.count)" }
    Pass "rune_cargo.ps1 presets reports $($pre.count) offline-verified presets (>=50)"

    $manifest = Join-Path $repoRoot 'examples\rust_static_50_slices\Rune.toml'
    $infoRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli info $manifest 2>&1) -join "`n"
    $infoObj = $infoRaw.Trim() | ConvertFrom-Json
    if (-not $infoObj.ok -or $infoObj.presets.Count -ne 10) { Fail "rune_cargo info invalid: $infoRaw" }
    Pass "rune_cargo.ps1 info reports 10 new presets & $($infoObj.exports.Count) exports"

    $tDefRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli test $manifest -Offline -Output 'build\rune_50_slices_def.exe' 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo test (def) failed: $tDefRaw" }
    $tDef = $tDefRaw.Trim() | ConvertFrom-Json
    if (-not $tDef.passed -or $tDef.exit_code -ne 42) { Fail "50_slices def invalid: $tDefRaw" }
    Pass "Offline 50_slices test (default) passed with exit=42 ($($tDef.bytes) B)"

    $tOptRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli test $manifest -Opt -Offline -Output 'build\rune_50_slices_opt.exe' 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo test (-Opt) failed: $tOptRaw" }
    $tOpt = $tOptRaw.Trim() | ConvertFrom-Json
    if (-not $tOpt.passed -or $tOpt.exit_code -ne 42) { Fail "50_slices opt invalid: $tOptRaw" }
    Pass "Offline 50_slices test (-Opt) passed with exit=42 ($($tOpt.bytes) B)"

    $allowedDlls = @('KERNEL32.DLL','USER32.DLL','GDI32.DLL','WS2_32.DLL','ADVAPI32.DLL','BCRYPT.DLL','BCRYPTPRIMITIVES.DLL','COMBASE.DLL','CRYPT32.DLL','NTDLL.DLL','SHELL32.DLL','OLE32.DLL','USERENV.DLL','VCRUNTIME140.DLL','API-MS-WIN-CRT-RUNTIME-L1-1-0.DLL','API-MS-WIN-CRT-STDIO-L1-1-0.DLL','API-MS-WIN-CRT-MATH-L1-1-0.DLL','API-MS-WIN-CRT-HEAP-L1-1-0.DLL','API-MS-WIN-CRT-STRING-L1-1-0.DLL','API-MS-WIN-CRT-LOCALE-L1-1-0.DLL','API-MS-WIN-CRT-CONVERT-L1-1-0.DLL','API-MS-WIN-CRT-FILESYSTEM-L1-1-0.DLL','API-MS-WIN-CRT-TIME-L1-1-0.DLL','API-MS-WIN-CRT-ENVIRONMENT-L1-1-0.DLL','API-MS-WIN-CRT-UTILITY-L1-1-0.DLL','API-MS-WIN-CORE-SYNCH-L1-2-0.DLL')
    foreach ($imp in $tDef.pe_imports) {
        if ($imp -notin $allowedDlls) { Fail "Unexpected custom DLL import: $imp" }
    }
    Pass "50_slices PE imports contain zero custom DLLs ($($tDef.pe_imports -join ', '))"

    # Invariants
    if ((Get-Content -LiteralPath (Join-Path $repoRoot 'compiler\runec.RuneSys')).Count -ne 1824) { Fail 'compiler/runec.RuneSys line count != 1824' }
    Pass 'Invariant: compiler/runec.RuneSys == 1,824 lines'
    if ((Get-Item -LiteralPath (Join-Path $repoRoot 'docs\API.csv')).Length -ne 37150) { Fail 'docs/API.csv bytes != 37150' }
    Pass 'Invariant: docs/API.csv == 37,150 B'

    Write-Host "P11_ALL_PASS checks=$passed"
} finally {
    Pop-Location
}
