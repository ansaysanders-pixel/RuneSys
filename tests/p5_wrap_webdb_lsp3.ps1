$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
$passed = 0
$tmpDir = Join-Path $env:TEMP ("rune_p5_suite_" + $PID)
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

function Assert-True([bool]$Cond, [string]$Msg) {
    if (-not $Cond) { throw "ASSERT FAILED: $Msg" }
    $script:passed++
    Write-Host "  [PASS] $Msg"
}

function Send-Lsp([IO.Stream]$InStream, [hashtable]$Obj) {
    $utf8 = [Text.UTF8Encoding]::new($false)
    $json = $Obj | ConvertTo-Json -Depth 12 -Compress
    $body = $utf8.GetBytes($json)
    $hdr = [Text.Encoding]::ASCII.GetBytes("Content-Length: $($body.Length)`r`n`r`n")
    $InStream.Write($hdr, 0, $hdr.Length)
    $InStream.Write($body, 0, $body.Length)
    $InStream.Flush()
}

function Read-Lsp([IO.Stream]$OutStream) {
    $utf8 = [Text.UTF8Encoding]::new($false)
    $hdrBytes = New-Object System.Collections.Generic.List[byte]
    while ($true) {
        $b = $OutStream.ReadByte()
        if ($b -lt 0) { throw 'Unexpected EOF reading LSP message' }
        $hdrBytes.Add([byte]$b)
        $c = $hdrBytes.Count
        if ($c -ge 4 -and $hdrBytes[$c - 4] -eq 13 -and $hdrBytes[$c - 3] -eq 10 -and $hdrBytes[$c - 2] -eq 13 -and $hdrBytes[$c - 1] -eq 10) {
            break
        }
    }
    $hdrText = [Text.Encoding]::ASCII.GetString($hdrBytes.ToArray())
    $len = -1
    foreach ($ln in ($hdrText -split "`r`n")) {
        if ($ln -match '^Content-Length:\s*(\d+)$') { $len = [int]$Matches[1] }
    }
    if ($len -lt 0) { throw "Missing Content-Length header: $hdrText" }
    $buf = New-Object byte[] $len
    $r = 0
    while ($r -lt $len) {
        $n = $OutStream.Read($buf, $r, $len - $r)
        if ($n -le 0) { throw 'Truncated LSP body' }
        $r += $n
    }
    return ($utf8.GetString($buf) | ConvertFrom-Json)
}

function Read-LspById([IO.Stream]$OutStream, [int]$Id) {
    while ($true) {
        $m = Read-Lsp $OutStream
        if ($null -ne $m.id -and [int]$m.id -eq $Id) { return $m }
    }
}

try {
    Write-Host '=== P5 Suite: Enum Const/Hex + GFN Line/Col + auto_wrap + Axum/SQLx + PDB Inspector + LSP v0.3.0 ==='

    # 1. Kernel enum const/hex + let[c:?]=cell(z)
    $s1Rn = Join-Path $tmpDir 'p5_enum.rn'
    $s1Src = @'
r4 named
const[A=10]
const[MAGIC=A*4+2]
enum[Code:OK=0,ANS=MAGIC,HEX=0x2A]
:u
  z=lit[0]
  let[c:?]=cell(z)
  v1=etag(Code,ANS)
  v2=etag(Code,HEX)
  ok=eq(v1,v2)
  store(c,v1)
  r=load(c)
  sel(ok,r,z)
'@
    [IO.File]::WriteAllText($s1Rn, $s1Src, [Text.ASCIIEncoding]::new())
    $s1Def = Join-Path $tmpDir 'p5_enum_def.exe'
    $s1Opt = Join-Path $tmpDir 'p5_enum_opt.exe'
    & .\runec.exe build $s1Rn -o $s1Def | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Kernel enum const/hex + let[c:?]=cell build (default)'
    & $s1Def
    Assert-True ($LASTEXITCODE -eq 42) 'Kernel enum const/hex + let[c:?]=cell exits 42 (default)'
    & .\runec.exe build $s1Rn -o $s1Opt --opt | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Kernel enum const/hex + let[c:?]=cell build (--opt)'
    & $s1Opt
    Assert-True ($LASTEXITCODE -eq 42) 'Kernel enum const/hex + let[c:?]=cell exits 42 (--opt)'

    # 2. Multiline gfn + struct + const exact line/col
    $s2Rn = Join-Path $tmpDir 'p5_gfn_lc.rn'
    $s2Src = @'
r4 named
gfn[id:T] T:T 0 endgfn
struct[C:P:a:8]
const[K=10]
:u
  z=lit[0]
  y=add(badvar,K)
'@
    [IO.File]::WriteAllText($s2Rn, $s2Src, [Text.ASCIIEncoding]::new())
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $lcOut = (& .\runec.exe check $s2Rn 2>&1) -join "`n"
    $lcEc = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    $lcObj = $lcOut | ConvertFrom-Json
    Assert-True ($lcEc -ne 0 -and $lcObj.err.code -eq 'E_NAMED_UNKNOWN' -and [int]$lcObj.err.line -eq 7 -and [int]$lcObj.err.col -eq 3) "Multiline gfn+struct+const reports exact line=7 col=3 (got line=$($lcObj.err.line) col=$($lcObj.err.col))"

    # 3. Offline rust_static_web_db (axum + sqlx_sqlite + auto_wrap plain Rust + auto_repr_c)
    $wdDefJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_rust_static.ps1 -Manifest examples/rust_static_web_db/Rune.toml -Output build/rust_static_web_db.exe -Offline) | Select-Object -Last 1
    Assert-True ($LASTEXITCODE -eq 0) 'Offline rust_static_web_db build (default)'
    $wdDef = $wdDefJson | ConvertFrom-Json
    Assert-True ($wdDef.mode -eq 'single-pass-native-coff') 'rust_static_web_db uses single-pass-native-coff'
    Assert-True (@($wdDef.rust_symbols) -contains 'rn_wrap_score_service') 'rust_static_web_db auto-wraps plain Rust score_service -> rn_wrap_score_service'
    .\build\rust_static_web_db.exe
    Assert-True ($LASTEXITCODE -eq 42) 'rust_static_web_db (default) exits 42'
    $customDef = @($wdDef.pe_imports | Where-Object { $_ -match 'RUST|BRIDGE|WEB_DB|SQLITE' })
    Assert-True ($customDef.Count -eq 0) 'rust_static_web_db (default) has zero custom DLL imports'

    $wdOptJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_rust_static.ps1 -Manifest examples/rust_static_web_db/Rune.toml -Output build/rust_static_web_db_opt.exe -Opt -Offline) | Select-Object -Last 1
    Assert-True ($LASTEXITCODE -eq 0) 'Offline rust_static_web_db build (--opt)'
    $wdOpt = $wdOptJson | ConvertFrom-Json
    .\build\rust_static_web_db_opt.exe
    Assert-True ($LASTEXITCODE -eq 42) 'rust_static_web_db (--opt) exits 42'
    $customOpt = @($wdOpt.pe_imports | Where-Object { $_ -match 'RUST|BRIDGE|WEB_DB|SQLITE' })
    Assert-True ($customOpt.Count -eq 0) 'rust_static_web_db (--opt) has zero custom DLL imports'

    # 4. Native PDB Inspector
    New-Item -ItemType Directory -Force -Path 'build' | Out-Null
    $dbgExe = Join-Path $repoRoot 'build/p5_dbg.exe'
    $dbgPdb = Join-Path $repoRoot 'build/p5_dbg.exe.pdb'
    Remove-Item -LiteralPath $dbgExe,$dbgPdb -Force -ErrorAction SilentlyContinue
    & .\runec.exe build $s1Rn -o $dbgExe --debug | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Native --debug builds p5_dbg.exe + .exe.pdb'
    $inspJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_pdb_inspect.ps1 -Exe $dbgExe) | Select-Object -Last 1
    Assert-True ($LASTEXITCODE -eq 0) 'rune_pdb_inspect.ps1 exits 0'
    $insp = $inspJson | ConvertFrom-Json
    Assert-True ($insp.ok -eq $true -and $insp.codeview_sig -eq 'RSDS' -and $insp.msf_valid -eq $true -and $insp.guid.Length -eq 36 -and [int]$insp.pdb_bytes -eq 61440) "PDB inspector verifies RSDS+MSF7.00+GUID (guid=$($insp.guid) bytes=$($insp.pdb_bytes))"

    # 5. Live stdio JSON-RPC LSP v0.3.0
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $repoRoot 'tools/rune_lsp.ps1') + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $inS = $proc.StandardInput.BaseStream
        $outS = $proc.StandardOutput.BaseStream
        $rootUri = ([Uri]::new($repoRoot)).AbsoluteUri
        $asyncMainPath = Join-Path $repoRoot 'examples/rust_static_async_cli/main.rn'
        $asyncUri = ([Uri]::new($asyncMainPath)).AbsoluteUri
        $docText = [IO.File]::ReadAllText($asyncMainPath)

        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ processId = $PID; rootUri = $rootUri; capabilities = @{} } }
        $init = Read-LspById $outS 1
        Assert-True ($init.result.serverInfo.version -eq '0.3.0' -and $init.result.capabilities.workspaceSymbolProvider -and $init.result.capabilities.signatureHelpProvider -and $init.result.capabilities.codeActionProvider) 'LSP v0.3.0 advertises workspaceSymbol/signatureHelp/codeAction'

        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'initialized'; params = @{} }
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = $asyncUri; languageId = 'runesys'; version = 1; text = $docText } } }
        $null = Read-Lsp $outS

        # workspace/symbol querying AppCfg
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 2; method = 'workspace/symbol'; params = @{ query = 'AppCfg' } }
        $ws = Read-LspById $outS 2
        $hitApp = @($ws.result | Where-Object { $_.name -eq 'AppCfg' -and $_.location.uri -like '*rust_static_async_cli*main.rn' }).Count -ge 1
        Assert-True $hitApp 'LSP workspace/symbol finds AppCfg in rust_static_async_cli/main.rn'

        # definition on use[examples/rust_static_async_cli/deps/async_cli_rs.rn]
        $docLines = $docText -split "`r?`n"
        $useLine = -1; $useCol = -1
        for ($i = 0; $i -lt $docLines.Count; $i++) {
            if ($docLines[$i] -match 'use\[') { $useLine = $i; $useCol = $docLines[$i].IndexOf('use[') + 5; break }
        }
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/definition'; params = @{ textDocument = @{ uri = $asyncUri }; position = @{ line = $useLine; character = $useCol } } }
        $udef = Read-LspById $outS 3
        Assert-True ($null -ne $udef.result -and $udef.result.uri -like '*async_cli_rs.rn' -and [int]$udef.result.range.start.line -eq 0) "LSP definition jumps use[...] to async_cli_rs.rn:0 (got $($udef.result.uri))"

        # signatureHelp inside `sset(AppCfg, port, `
        $sigDoc = $docText + "`n  sset(AppCfg, port, "
        $sigUri = 'file:///tmp/p5_sig.rn'
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = $sigUri; languageId = 'runesys'; version = 1; text = $sigDoc } } }
        $null = Read-Lsp $outS
        $sigLine = ($sigDoc -split "`n").Count - 1
        $sigCol = (($sigDoc -split "`n")[$sigLine]).Length
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 4; method = 'textDocument/signatureHelp'; params = @{ textDocument = @{ uri = $sigUri }; position = @{ line = $sigLine; character = $sigCol } } }
        $sh = Read-LspById $outS 4
        Assert-True ($null -ne $sh.result -and [int]$sh.result.activeParameter -eq 2 -and $sh.result.signatures[0].label -like '*sset*') "LSP signatureHelp returns sset signature with activeParameter=2"

        # codeAction for E_CAP_UNDECLARED
        $caUri = 'file:///tmp/p5_ca.rn'
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = $caUri; languageId = 'runesys'; version = 1; text = "r4 named`n:u lit[0]`n" } } }
        $null = Read-Lsp $outS
        Send-Lsp $inS @{
            jsonrpc = '2.0'; id = 5; method = 'textDocument/codeAction'
            params = @{
                textDocument = @{ uri = $caUri }
                range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 8 } }
                context = @{ diagnostics = @(@{ code = 'E_CAP_UNDECLARED'; message = 'cap'; range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 1 } } }) }
            }
        }
        $ca = Read-LspById $outS 5
        $hasFix = @($ca.result | Where-Object { $_.kind -eq 'quickfix' -and ([string]$_.edit.changes.$caUri[0].newText).Contains('cap[') }).Count -ge 1
        Assert-True $hasFix 'LSP codeAction returns quickfix adding cap[...] for E_CAP_UNDECLARED'

        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 6; method = 'shutdown'; params = $null }
        $null = Read-LspById $outS 6
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
        $proc.WaitForExit(5000) | Out-Null
    } finally {
        if (-not $proc.HasExited) { $proc.Kill() }
        $proc.Dispose()
    }

    Write-Host "PASS p5_wrap_webdb_lsp3: $passed checks passed"
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    Pop-Location
}
