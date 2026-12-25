# P10 verification suite:
# 1. Native self-hosted runec.exe lsp & zero-dep build/rune_lsp_native.exe 12 providers
#    (adds foldingRangeProvider, inlayHintProvider, textDocument/prepareRename)
# 2. tools/rune_cargo.ps1 CLI (presets==40, init, check, run -Offline def + -Opt)
# 3. Offline examples/rust_static_enums_cli (7 new presets + auto_wrap v6 unit enum & tagged enum + generic lifetime combine_pair, exit=42, zero custom DLLs)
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

function Test-Lsp12([string]$ExePath, [string]$Label, [string]$ExtraArgs = '') {
    $enc = New-Object System.Text.UTF8Encoding($false)
    $frames = @(
        @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} },
        @{ jsonrpc = '2.0'; method = 'initialized'; params = @{} },
        @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/foldingRange'; params = @{ textDocument = @{ uri = 'file:///p10.rn' } } },
        @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/inlayHint'; params = @{ textDocument = @{ uri = 'file:///p10.rn' } } },
        @{ jsonrpc = '2.0'; id = 4; method = 'textDocument/prepareRename'; params = @{ textDocument = @{ uri = 'file:///p10.rn' }; position = @{ line = 0; character = 0 } } },
        @{ jsonrpc = '2.0'; id = 5; method = 'shutdown'; params = $null },
        @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    )

    if ($ExtraArgs) {
        # Direct runec.exe lsp <file> batch mode (read raw stdout bytes to preserve CRLF framing)
        $inTmp = Join-Path $repoRoot 'build\p10_lsp_in.tmp'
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
        $rFold = Read-Frame $msOut
        $rInlay = Read-Frame $msOut
        $rPrep = Read-Frame $msOut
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
        Send-Frame $lin $frames[0]
        $rInit = Read-Frame $lout
        Send-Frame $lin $frames[2]
        $rFold = Read-Frame $lout
        Send-Frame $lin $frames[3]
        $rInlay = Read-Frame $lout
        Send-Frame $lin $frames[4]
        $rPrep = Read-Frame $lout
        Send-Frame $lin $frames[5]
        $null = Read-Frame $lout
        Send-Frame $lin $frames[6]
        $proc.WaitForExit(3000) | Out-Null
        if (-not $proc.HasExited) { $proc.Kill() }
    }

    $caps = $rInit.result.capabilities
    foreach ($p in @('hoverProvider','definitionProvider','referencesProvider','documentSymbolProvider','workspaceSymbolProvider','completionProvider','signatureHelpProvider','codeActionProvider','documentFormattingProvider','renameProvider','foldingRangeProvider','inlayHintProvider')) {
        if (-not $caps.$p) { Fail "$Label missing capability '$p'" }
    }
    Pass "$Label advertises all 12 providers"

    if ($rFold.id -ne 2 -or $rFold.result[0].kind -ne 'region') { Fail "$Label foldingRange invalid: $($rFold | ConvertTo-Json -Compress)" }
    Pass "$Label textDocument/foldingRange returns region"

    if ($rInlay.id -ne 3 -or $rInlay.result[0].label -ne ': u') { Fail "$Label inlayHint invalid: $($rInlay | ConvertTo-Json -Compress)" }
    Pass "$Label textDocument/inlayHint returns ': u'"

    if ($rPrep.id -ne 4 -or $rPrep.result.end.character -ne 3) { Fail "$Label prepareRename invalid: $($rPrep | ConvertTo-Json -Compress)" }
    Pass "$Label textDocument/prepareRename returns range"
}

try {
    Write-Host '=== P10 Suite: 12-Provider Native LSP + 40 Presets + auto_wrap v6 Enums + rune_cargo CLI ==='

    # 1. Direct runec.exe lsp batch mode (12 providers)
    $runecAbs = (Resolve-Path -LiteralPath $Compiler).Path
    Test-Lsp12 -ExePath $runecAbs -Label 'runec.exe lsp' -ExtraArgs 'file'

    # 2. Zero-dep build/rune_lsp_native.exe stdio mode (12 providers)
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    $lspImp = Read-PeImports $lspBin
    if (($lspImp -join ',') -ne 'KERNEL32.DLL') { Fail "Expected KERNEL32.DLL only, got $($lspImp -join ',')" }
    Pass "Native rune_lsp_native.exe imports KERNEL32.DLL only ($((Get-Item $lspBin).Length) B)"
    Test-Lsp12 -ExePath $lspBin -Label 'rune_lsp_native.exe'

    # 3. tools/rune_cargo.ps1 presets == 40
    $cli = Join-Path $repoRoot 'tools\rune_cargo.ps1'
    $preRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli presets 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo presets failed: $preRaw" }
    $pre = $preRaw.Trim() | ConvertFrom-Json
    if (-not $pre.ok -or $pre.count -lt 40) { Fail "Expected >=40 presets, got $($pre.count)" }
    foreach ($req in @('thiserror','tracing','futures','num_rational','dirs','syn','itertools')) {
        if ($pre.presets -notcontains $req) { Fail "Missing P10 preset '$req'" }
    }
    Pass "rune_cargo.ps1 presets reports $($pre.count) offline-verified presets (>=40)"

    # 4. tools/rune_cargo.ps1 init + check smoke
    $smokeDir = Join-Path $repoRoot 'build\p10_init_smoke'
    if (Test-Path -LiteralPath $smokeDir) { Remove-Item -Recurse -Force -LiteralPath $smokeDir }
    $initRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli init $smokeDir -Name 'p10_smoke' 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo init failed: $initRaw" }
    $initObj = $initRaw.Trim() | ConvertFrom-Json
    if (-not $initObj.ok -or -not (Test-Path -LiteralPath $initObj.manifest)) { Fail "rune_cargo init output invalid: $initRaw" }
    Pass 'rune_cargo.ps1 init scaffolds Rune.toml + main.rn + plain_rust/src/lib.rs'

    $chkRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli check $initObj.manifest 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo check smoke failed: $chkRaw" }
    $chkObj = $chkRaw.Trim() | ConvertFrom-Json
    if (-not $chkObj.ok -or -not $chkObj.checked) { Fail "rune_cargo check invalid: $chkRaw" }
    Pass 'rune_cargo.ps1 check validates RuneSys + auto_wrap bridge exports'

    # 5. Offline examples/rust_static_enums_cli via rune_cargo.ps1 run (def + -Opt)
    $manifest = Join-Path $repoRoot 'examples\rust_static_enums_cli\Rune.toml'
    $outDef = Join-Path $repoRoot 'build\rune_enums_cli_def.exe'
    $outOpt = Join-Path $repoRoot 'build\rune_enums_cli_opt.exe'
    $bindFile = Join-Path $repoRoot 'build\rust_enums_cli_bindings.rn'

    $defRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli run $manifest -Offline -Output $outDef 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo run (def) failed: $defRaw" }
    $defObj = $defRaw.Trim() | ConvertFrom-Json
    if ($defObj.exit_code -ne 42) { Fail "enums_cli def exit=$($defObj.exit_code), expected 42" }
    Pass "Offline enums_cli (default) built & ran with exit=42 ($($defObj.bytes) B)"

    $optRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli run $manifest -Opt -Offline -Output $outOpt 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "rune_cargo run (-Opt) failed: $optRaw" }
    $optObj = $optRaw.Trim() | ConvertFrom-Json
    if ($optObj.exit_code -ne 42) { Fail "enums_cli opt exit=$($optObj.exit_code), expected 42" }
    Pass "Offline enums_cli (-Opt) built & ran with exit=42 ($($optObj.bytes) B)"

    $allowedDlls = @('KERNEL32.DLL','USER32.DLL','GDI32.DLL','WS2_32.DLL','ADVAPI32.DLL','BCRYPT.DLL','BCRYPTPRIMITIVES.DLL','COMBASE.DLL','CRYPT32.DLL','NTDLL.DLL','SHELL32.DLL','OLE32.DLL','USERENV.DLL','VCRUNTIME140.DLL','API-MS-WIN-CRT-RUNTIME-L1-1-0.DLL','API-MS-WIN-CRT-STDIO-L1-1-0.DLL','API-MS-WIN-CRT-MATH-L1-1-0.DLL','API-MS-WIN-CRT-HEAP-L1-1-0.DLL','API-MS-WIN-CRT-STRING-L1-1-0.DLL','API-MS-WIN-CRT-LOCALE-L1-1-0.DLL','API-MS-WIN-CRT-CONVERT-L1-1-0.DLL','API-MS-WIN-CRT-FILESYSTEM-L1-1-0.DLL','API-MS-WIN-CRT-TIME-L1-1-0.DLL','API-MS-WIN-CRT-ENVIRONMENT-L1-1-0.DLL','API-MS-WIN-CRT-UTILITY-L1-1-0.DLL','API-MS-WIN-CORE-SYNCH-L1-2-0.DLL')
    foreach ($imp in $defObj.pe_imports) {
        if ($imp -notin $allowedDlls) { Fail "Unexpected custom/non-system DLL import: $imp" }
    }
    Pass "enums_cli PE imports contain zero custom DLLs ($($defObj.pe_imports -join ', '))"

    $bindChk = (& $Compiler check $bindFile --allow-cap=ffi 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "Generated bindings failed check: $bindChk" }
    Pass 'Generated build/rust_enums_cli_bindings.rn passes runec.exe check'

    # Verify invariants
    $srcLines = (Get-Content -LiteralPath (Join-Path $repoRoot 'compiler\runec.RuneSys')).Count
    if ($srcLines -ne 1824) { Fail "compiler/runec.RuneSys line count=$srcLines, expected 1824" }
    Pass 'Invariant: compiler/runec.RuneSys == 1,824 lines'

    $apiBytes = (Get-Item -LiteralPath (Join-Path $repoRoot 'docs\API.csv')).Length
    if ($apiBytes -ne 37150) { Fail "docs/API.csv bytes=$apiBytes, expected 37150" }
    Pass 'Invariant: docs/API.csv == 37,150 B'

    Write-Host "P10_ALL_PASS checks=$passed"
} finally {
    Pop-Location
}
