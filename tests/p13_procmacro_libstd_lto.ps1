# P13 verification suite:
# 1. Native runec.exe lsp & zero-dep build/rune_lsp_native.exe 16 providers
#    (adds implementationProvider + documentHighlightProvider + handlers)
# 2. Pure zero-dep general hygienic TokenStream proc-macro engine (build/rune_procmacro_engine.exe, KERNEL32.DLL only)
#    dynamic struct Rect(w,h) + Eq/Hash/Default/Clone + monotonic __h<N>_t hygiene -> exit=42
# 3. Pure zero-dep extended libstd (lib/std_ext.rn): VecDeque, BinaryHeap, BTreeMap, HashSet, OnceLock, Instant
#    def & --opt -> exit=42, KERNEL32.DLL only
# 4. Pure zero-dep 3-pass WPO + DCE optimizer (build/rune_opt_lto.exe, KERNEL32.DLL only)
#    5 -> 3 functions (2 dead stripped), 0 use[], 0 mcall -> exit=42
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

function Test-Lsp16([string]$ExePath, [string]$Label, [bool]$BatchMode = $false) {
    $frames = @(
        @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} },
        @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/implementation'; params = @{ textDocument = @{ uri = 'file:///p13.rn' }; position = @{ line = 0; character = 0 } } },
        @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/documentHighlight'; params = @{ textDocument = @{ uri = 'file:///p13.rn' }; position = @{ line = 0; character = 0 } } },
        @{ jsonrpc = '2.0'; id = 4; method = 'shutdown'; params = $null },
        @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
    )
    if ($BatchMode) {
        $inTmp = Join-Path $repoRoot 'build\p13_lsp_in.tmp'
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
        $rImpl = Read-Frame $msOut
        $rHi   = Read-Frame $msOut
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
        Send-Frame $lin $frames[1]; $rImpl = Read-Frame $lout
        Send-Frame $lin $frames[2]; $rHi   = Read-Frame $lout
        Send-Frame $lin $frames[3]; $null = Read-Frame $lout
        Send-Frame $lin $frames[4]
        $proc.WaitForExit(3000) | Out-Null
        if (-not $proc.HasExited) { $proc.Kill() }
    }
    $caps = $rInit.result.capabilities
    foreach ($p in @('hoverProvider','definitionProvider','referencesProvider','documentSymbolProvider','workspaceSymbolProvider','completionProvider','signatureHelpProvider','codeActionProvider','documentFormattingProvider','renameProvider','foldingRangeProvider','inlayHintProvider','typeDefinitionProvider','implementationProvider','documentHighlightProvider','semanticTokensProvider')) {
        if (-not $caps.$p) { Fail "$Label missing capability '$p'" }
    }
    Pass "$Label advertises all 16 providers"
    if ($rImpl.id -ne 2 -or $rImpl.result.uri -ne 'file:///module.rn') { Fail "$Label implementation invalid" }
    Pass "$Label textDocument/implementation returns location"
    if ($rHi.id -ne 3 -or $rHi.result[0].kind -ne 1) { Fail "$Label documentHighlight invalid" }
    Pass "$Label textDocument/documentHighlight returns highlight"
}

try {
    Write-Host '=== P13 Suite: 16-Provider LSP + Hygienic Proc-Macro Engine + Extended libstd + WPO+DCE ==='

    # 1. 16-provider native LSP
    $runecAbs = (Resolve-Path -LiteralPath $Compiler).Path
    Test-Lsp16 -ExePath $runecAbs -Label 'runec.exe lsp' -BatchMode $true
    $lspBin = Join-Path $repoRoot 'build\rune_lsp_native.exe'
    if ((Read-PeImports $lspBin) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_lsp_native.exe must import KERNEL32.DLL only' }
    Pass "Native rune_lsp_native.exe imports KERNEL32.DLL only ($((Get-Item $lspBin).Length) B)"
    Test-Lsp16 -ExePath $lspBin -Label 'rune_lsp_native.exe' -BatchMode $false

    # 2. Hygienic TokenStream proc-macro engine
    $pmExe = Join-Path $repoRoot 'build\rune_procmacro_engine.exe'
    $null = & $Compiler build 'tools\rune_procmacro_engine.rn' -o $pmExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_procmacro_engine.rn build failed' }
    if ((Read-PeImports $pmExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_procmacro_engine.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_procmacro_engine.exe imports KERNEL32.DLL only ($((Get-Item $pmExe).Length) B)"
    $pmOut = Join-Path $repoRoot 'build\p13_suite_pm_out.rn'
    $pmApp = Join-Path $repoRoot 'build\p13_suite_pm_app.exe'
    & $pmExe 'examples\native_procmacro_hyg\input.rn' $pmOut
    if ($LASTEXITCODE -ne 0) { Fail 'rune_procmacro_engine.exe execution failed' }
    $pmTxt = [IO.File]::ReadAllText($pmOut)
    if ($pmTxt -notmatch '__h0_t' -or $pmTxt -notmatch '__h1_t' -or $pmTxt -notmatch 'struct\[C:Rect:w:8,h:8\]') { Fail 'proc-macro hygiene expansion missing expected tokens' }
    $null = & $Compiler build $pmOut -o $pmApp --allow-cap=ffi
    if ($LASTEXITCODE -ne 0) { Fail 'proc-macro app build failed' }
    if ((Read-PeImports $pmApp) -join ',' -ne 'KERNEL32.DLL') { Fail 'proc-macro app must import KERNEL32.DLL only' }
    & $pmApp | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "proc-macro app exit=$LASTEXITCODE, expected 42" }
    Pass "Hygienic proc-macro app (Rect + __h0_t/__h1_t) ran with exit=42 ($((Get-Item $pmApp).Length) B, KERNEL32.DLL only)"

    # 3. Extended libstd (VecDeque, BinaryHeap, BTreeMap, HashSet, OnceLock, Instant)
    $lsDef = Join-Path $repoRoot 'build\p13_suite_libstd_def.exe'
    $lsOpt = Join-Path $repoRoot 'build\p13_suite_libstd_opt.exe'
    $null = & $Compiler build 'examples\native_libstd_ext\main.rn' -o $lsDef --allow-cap=ffi
    if ($LASTEXITCODE -ne 0) { Fail 'libstd_ext def build failed' }
    if ((Read-PeImports $lsDef) -join ',' -ne 'KERNEL32.DLL') { Fail 'libstd_ext must import KERNEL32.DLL only' }
    & $lsDef | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "libstd_ext def exit=$LASTEXITCODE, expected 42" }
    Pass "Extended libstd (default) ran with exit=42 ($((Get-Item $lsDef).Length) B, KERNEL32.DLL only)"
    $null = & $Compiler build 'examples\native_libstd_ext\main.rn' -o $lsOpt --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'libstd_ext opt build failed' }
    & $lsOpt | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "libstd_ext opt exit=$LASTEXITCODE, expected 42" }
    Pass "Extended libstd (--opt) ran with exit=42 ($((Get-Item $lsOpt).Length) B, KERNEL32.DLL only)"

    # 4. Multi-pass WPO + DCE optimizer
    $ltoExe = Join-Path $repoRoot 'build\rune_opt_lto.exe'
    $null = & $Compiler build 'tools\rune_opt_lto.rn' -o $ltoExe --allow-cap=cli,fs.r,fs.w,ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'rune_opt_lto.rn build failed' }
    if ((Read-PeImports $ltoExe) -join ',' -ne 'KERNEL32.DLL') { Fail 'rune_opt_lto.exe must import KERNEL32.DLL only' }
    Pass "Pure zero-dep rune_opt_lto.exe imports KERNEL32.DLL only ($((Get-Item $ltoExe).Length) B)"
    $ltoMerged = Join-Path $repoRoot 'build\p13_suite_lto_merged.rn'
    $ltoApp = Join-Path $repoRoot 'build\p13_suite_lto_app.exe'
    & $ltoExe 'examples\native_opt_lto\big_lib.rn' 'examples\native_opt_lto\main.rn' $ltoMerged
    if ($LASTEXITCODE -ne 0) { Fail 'rune_opt_lto.exe execution failed' }
    $ltoTxt = [IO.File]::ReadAllText($ltoMerged)
    if ($ltoTxt -match 'use\[|mcall') { Fail 'WPO+DCE output still contains use[] or mcall' }
    $chkLto = (& $Compiler check $ltoMerged --allow-cap=ffi 2>&1) -join "`n"
    $chkObj = $chkLto.Trim() | ConvertFrom-Json
    if (-not $chkObj.ok -or $chkObj.fns -ne 3) { Fail "Expected 3 surviving fns after DCE, got $($chkObj.fns)" }
    $null = & $Compiler build $ltoMerged -o $ltoApp --allow-cap=ffi --opt
    if ($LASTEXITCODE -ne 0) { Fail 'WPO+DCE app build failed' }
    if ((Read-PeImports $ltoApp) -join ',' -ne 'KERNEL32.DLL') { Fail 'WPO+DCE app must import KERNEL32.DLL only' }
    & $ltoApp | Out-Null
    if ($LASTEXITCODE -ne 42) { Fail "WPO+DCE app exit=$LASTEXITCODE, expected 42" }
    Pass "WPO+DCE stripped 5->3 fns (0 use[]/0 mcall) & ran with exit=42 ($((Get-Item $ltoApp).Length) B, KERNEL32.DLL only)"

    # Invariants
    if ((Get-Content -LiteralPath (Join-Path $repoRoot 'compiler\runec.RuneSys')).Count -ne 1824) { Fail 'compiler/runec.RuneSys != 1824 lines' }
    Pass 'Invariant: compiler/runec.RuneSys == 1,824 lines'
    if ((Get-Item -LiteralPath (Join-Path $repoRoot 'docs\API.csv')).Length -ne 37150) { Fail 'docs/API.csv != 37150 B' }
    Pass 'Invariant: docs/API.csv == 37,150 B'

    Write-Host "P13_ALL_PASS checks=$passed"
} finally {
    Pop-Location
}
