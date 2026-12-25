$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
$passed = 0
$tmpDir = Join-Path $env:TEMP ("rune_p4_suite_" + $PID)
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
    Write-Host '=== P4 Suite: Kernel Const Eval + Line/Col + Async CLI + PDB + LSP v0.2.0 ==='

    # 1. Kernel compile-time const expressions (def & --opt)
    $constRn = Join-Path $tmpDir 'p4_const.rn'
    $constSrc = @'
r4 named
const[A=10]
const[B=A*4+2]
const[C=2+A*4]
const[MASK=1<<5]
const[HEX=0x20+10]
const[D=MASK|10]
const[E=100-58]
const[F=84/2]
const[G=99%57]
const[H=255&42]
const[I=64>>1+10]
const[J=32^10]
:u
  f42=lit[42]
  vb=const(B) vc=const(C) vh=const(HEX) vd=const(D) ve=const(E)
  vf=const(F) vg=const(G) vx=const(H) vi=const(I) vj=const(J)
  cb=eq(vb,f42) cc=eq(vc,f42) ch=eq(vh,f42) cd=eq(vd,f42) ce=eq(ve,f42)
  cf=eq(vf,f42) cg=eq(vg,f42) cx=eq(vx,f42) ci=eq(vi,f42) cj=eq(vj,f42)
  z=lit[0] one=lit[1]
  s1=sel(cb,one,z) s2=sel(cc,one,z) s3=sel(ch,one,z) s4=sel(cd,one,z) s5=sel(ce,one,z)
  s6=sel(cf,one,z) s7=sel(cg,one,z) s8=sel(cx,one,z) s9=sel(ci,one,z) s10=sel(cj,one,z)
  a1=add(s1,s2) a2=add(s3,s4) a3=add(s5,s6) a4=add(s7,s8) a5=add(s9,s10)
  b1=add(a1,a2) b2=add(a3,a4) b3=add(b1,b2) tot=add(b3,a5)
  k10=lit[10] ok=eq(tot,k10) sel(ok,f42,z)
'@
    [IO.File]::WriteAllText($constRn, $constSrc, [Text.ASCIIEncoding]::new())
    $defExe = Join-Path $tmpDir 'p4_const_def.exe'
    $optExe = Join-Path $tmpDir 'p4_const_opt.exe'
    & .\runec.exe build $constRn -o $defExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Kernel const expressions build (default)'
    & $defExe
    Assert-True ($LASTEXITCODE -eq 42) 'Kernel 12 const expressions evaluate to 42 (default)'
    & .\runec.exe build $constRn -o $optExe --opt | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Kernel const expressions build (--opt)'
    & $optExe
    Assert-True ($LASTEXITCODE -eq 42) 'Kernel 12 const expressions evaluate to 42 (--opt)'

    # 2. Multiline line/col after struct + const
    $lcRn = Join-Path $tmpDir 'p4_lc.rn'
    $lcSrc = "r4 named`nstruct[C:P:a:8]`nconst[K=10]`n:u`n  y=add(badvar,K)`n"
    [IO.File]::WriteAllText($lcRn, $lcSrc, [Text.ASCIIEncoding]::new())
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $lcOut = (& .\runec.exe check $lcRn 2>&1) -join "`n"
    $lcEc = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    $lcObj = $lcOut | ConvertFrom-Json
    Assert-True ($lcEc -ne 0 -and $lcObj.err.code -eq 'E_NAMED_UNKNOWN' -and [int]$lcObj.err.line -eq 5 -and [int]$lcObj.err.col -eq 3) "Multiline struct+const E_NAMED_UNKNOWN reports exact line=5 col=3 (got line=$($lcObj.err.line) col=$($lcObj.err.col))"

    # 3. Offline tokio + reqwest + clap + auto_scan + auto_repr_c
    $asyncDefJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_rust_static.ps1 -Manifest examples/rust_static_async_cli/Rune.toml -Output build/rust_static_async_cli.exe -Offline) | Select-Object -Last 1
    Assert-True ($LASTEXITCODE -eq 0) 'Offline rust_static_async_cli build (default)'
    $asyncDef = $asyncDefJson | ConvertFrom-Json
    Assert-True ($asyncDef.mode -eq 'single-pass-native-coff') 'rust_static_async_cli uses single-pass-native-coff'
    .\build\rust_static_async_cli.exe
    Assert-True ($LASTEXITCODE -eq 42) 'rust_static_async_cli (default) exits 42'
    $customDllsDef = @($asyncDef.pe_imports | Where-Object { $_ -match 'RUST|BRIDGE|ASYNC_CLI' })
    Assert-True ($customDllsDef.Count -eq 0) 'rust_static_async_cli (default) has zero custom DLL imports'

    $asyncOptJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_rust_static.ps1 -Manifest examples/rust_static_async_cli/Rune.toml -Output build/rust_static_async_cli_opt.exe -Opt -Offline) | Select-Object -Last 1
    Assert-True ($LASTEXITCODE -eq 0) 'Offline rust_static_async_cli build (--opt)'
    $asyncOpt = $asyncOptJson | ConvertFrom-Json
    .\build\rust_static_async_cli_opt.exe
    Assert-True ($LASTEXITCODE -eq 42) 'rust_static_async_cli (--opt) exits 42'
    $customDllsOpt = @($asyncOpt.pe_imports | Where-Object { $_ -match 'RUST|BRIDGE|ASYNC_CLI' })
    Assert-True ($customDllsOpt.Count -eq 0) 'rust_static_async_cli (--opt) has zero custom DLL imports'

    # 4. Native --debug PDB emission
    New-Item -ItemType Directory -Force -Path 'build' | Out-Null
    $dbgExe = Join-Path $repoRoot 'build/p4_dbg.exe'
    $dbgPdb = Join-Path $repoRoot 'build/p4_dbg.exe.pdb'
    Remove-Item -LiteralPath $dbgExe,$dbgPdb -Force -ErrorAction SilentlyContinue
    & .\runec.exe build $constRn -o $dbgExe --debug | Out-Null
    Assert-True ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $dbgExe) -and (Test-Path -LiteralPath $dbgPdb)) 'Native --debug emits .exe and .pdb'
    & $dbgExe
    Assert-True ($LASTEXITCODE -eq 42) 'Native --debug executable exits 42'
    $pdbBytes = [IO.File]::ReadAllBytes($dbgPdb)
    $pdbMagic = [Text.Encoding]::ASCII.GetString($pdbBytes, 0, [Math]::Min(28, $pdbBytes.Length))
    Assert-True ($pdbMagic.StartsWith('Microsoft C/C++ MSF 7.00')) "PDB starts with MSF 7.00 magic (len=$($pdbBytes.Length))"
    $exeBytes = [IO.File]::ReadAllBytes($dbgExe)
    $peOff = [BitConverter]::ToInt32($exeBytes, 0x3C)
    $optOff = $peOff + 24
    $dbgRva = [BitConverter]::ToUInt32($exeBytes, $optOff + 160)
    Assert-True ($dbgRva -ne 0) "PE32+ Debug Directory RVA is non-zero (rva=$dbgRva)"

    # 5. Live stdio JSON-RPC LSP v0.2.0 tests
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
        $uri = 'file:///tmp/p4_lsp_sample.rn'
        $docText = [IO.File]::ReadAllText((Join-Path $repoRoot 'examples/rust_static_async_cli/main.rn'))

        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ processId = $PID; rootUri = $null; capabilities = @{} } }
        $init = Read-LspById $outS 1
        Assert-True ((@('0.2.0','0.3.0') -contains $init.result.serverInfo.version) -and $init.result.capabilities.completionProvider -and $init.result.capabilities.definitionProvider -and $init.result.capabilities.referencesProvider -and $init.result.capabilities.renameProvider) 'LSP v0.2.0+ advertises completion/definition/references/rename'

        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'initialized'; params = @{} }
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = $uri; languageId = 'runesys'; version = 1; text = $docText } } }
        # Consume publishDiagnostics
        $diag = Read-Lsp $outS
        Assert-True ($diag.method -eq 'textDocument/publishDiagnostics' -and @($diag.params.diagnostics).Count -eq 0) 'LSP didOpen publishes 0 diagnostics for valid async_cli main.rn'

        # completion on "BA" (should include BASE_W)
        $compDoc = $docText + "`nBA"
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'textDocument/didChange'; params = @{ textDocument = @{ uri = $uri; version = 2 }; contentChanges = @(@{ text = $compDoc }) } }
        $null = Read-Lsp $outS
        $lastLine = ($compDoc -split "`n").Count - 1
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/completion'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = $lastLine; character = 2 } } }
        $comp = Read-LspById $outS 2
        $hasBaseW = @($comp.result.items | Where-Object { $_.label -eq 'BASE_W' }).Count -ge 1
        Assert-True $hasBaseW 'LSP completion includes local const BASE_W'

        # definition on BASE_W usage (`bw=const(BASE_W)` -> line 29)
        $docLines = $compDoc -split "`r?`n"
        $useLine = -1; $useCol = -1
        for ($i = 0; $i -lt $docLines.Count; $i++) {
            if ($docLines[$i] -match 'const\((BASE_W)\)') { $useLine = $i; $useCol = $Matches[0].IndexOf('BASE_W') + $docLines[$i].IndexOf($Matches[0]) }
        }
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 3; method = 'textDocument/definition'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = $useLine; character = $useCol } } }
        $def = Read-LspById $outS 3
        Assert-True ($null -ne $def.result -and [int]$def.result.range.start.line -eq 1) "LSP definition jumps BASE_W to line 1 (got $($def.result.range.start.line))"

        # references on BASE_W (definition + usage = 2)
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 4; method = 'textDocument/references'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = $useLine; character = $useCol }; context = @{ includeDeclaration = $true } } }
        $refs = Read-LspById $outS 4
        Assert-True (@($refs.result).Count -eq 2) "LSP references finds 2 occurrences of BASE_W (got $(@($refs.result).Count))"

        # rename BASE_W -> BASE_WEIGHT
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 5; method = 'textDocument/rename'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = $useLine; character = $useCol }; newName = 'BASE_WEIGHT' } }
        $ren = Read-LspById $outS 5
        $renEdits = @($ren.result.changes.$uri)
        Assert-True ($renEdits.Count -eq 2 -and $renEdits[0].newText -eq 'BASE_WEIGHT') "LSP rename emits 2 WorkspaceEdits for BASE_W -> BASE_WEIGHT"

        # rename reserved keyword `const` -> expect JSON-RPC -32602
        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 6; method = 'textDocument/rename'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = 1; character = 1 }; newName = 'my_const' } }
        $renKw = Read-LspById $outS 6
        Assert-True ($null -ne $renKw.error -and [int]$renKw.error.code -eq -32602) "LSP rename rejects keyword 'const' with -32602"

        Send-Lsp $inS @{ jsonrpc = '2.0'; id = 7; method = 'shutdown'; params = $null }
        $null = Read-LspById $outS 7
        Send-Lsp $inS @{ jsonrpc = '2.0'; method = 'exit'; params = $null }
        $proc.WaitForExit(5000) | Out-Null
    } finally {
        if (-not $proc.HasExited) { $proc.Kill() }
        $proc.Dispose()
    }

    Write-Host "PASS p4_const_lsp_async: $passed checks passed"
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    Pop-Location
}
