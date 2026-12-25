$ErrorActionPreference = 'Stop'
$passed = 0

function Read-AsciiZ([byte[]]$Bytes, [int]$Offset) {
  $e = $Offset
  while ($e -lt $Bytes.Length -and $Bytes[$e] -ne 0) { $e++ }
  return [Text.Encoding]::ASCII.GetString($Bytes, $Offset, $e - $Offset)
}

function Assert-NoCustomDll([string]$ExePath) {
  $bytes = [IO.File]::ReadAllBytes($ExePath)
  $peOff = [BitConverter]::ToInt32($bytes, 0x3C)
  $optOff = $peOff + 24
  $magic = [BitConverter]::ToUInt16($bytes, $optOff)
  if ($magic -ne 0x20B) { throw "Not PE32+: $ExePath" }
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
    throw "Unmapped RVA $rva in $ExePath"
  }
  $dlls = @()
  if ($impRva -ne 0) {
    $off = & $rvaToOff $impRva
    while ($true) {
      $nameRva = [BitConverter]::ToUInt32($bytes, $off + 12)
      if ($nameRva -eq 0) { break }
      $dlls += (Read-AsciiZ $bytes (& $rvaToOff $nameRva)).ToUpperInvariant()
      $off += 20
    }
  }
  $uniq = @($dlls | Sort-Object -Unique)
  foreach ($d in $uniq) {
    if ($d -like '*RUNE*' -or $d -eq 'RUST' -or $d -like '*RUST*.DLL') {
      throw "Unexpected custom DLL import '$d' in $ExePath"
    }
  }
  return ($uniq -join ',')
}

$tmp = Join-Path $env:TEMP 'rs_p3_suite'
if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
New-Item -ItemType Directory -Force $tmp | Out-Null

# 1-2. Native single-pass `runec --emit-obj` COFF audit (def & --opt)
$rnC = Join-Path $tmp 'coff_audit.rn'
$srcC = @'
r4 named cap[ffi] use[std/stage5_libstd_full.rn] ext[rust:rs_add,rs_mul]
:u a=lit[19] b=lit[23] t=mcall(0,15) c=xcall(0,a,b) d=xcall(1,a,b) z=lit[0] eqz=eq(t,z) s=sel(eqz,a,z) cd=add(c,d) sub(cd,s)
'@
[IO.File]::WriteAllText($rnC, $srcC, [Text.ASCIIEncoding]::new())
foreach ($mode in @('def', 'opt')) {
  $obj = Join-Path $tmp "coff_$mode.obj"
  $argsB = @('build', $rnC, '--emit-obj', '-o', $obj, '--allow-cap=ffi')
  if ($mode -eq 'opt') { $argsB += '--opt' }
  $bo = (& .\runec.exe @argsB 2>&1) -join "`n"
  if ($LASTEXITCODE -ne 0) { throw "emit-obj ($mode) failed: $bo" }
  $b = [IO.File]::ReadAllBytes($obj)
  $mach = [BitConverter]::ToUInt16($b, 0)
  $symOff = [BitConverter]::ToUInt32($b, 8)
  $nSym = [BitConverter]::ToUInt32($b, 12)
  $strOff = [int]($symOff + $nSym * 18)
  $relPtr = [BitConverter]::ToUInt32($b, 20 + 24)
  $nRel = [BitConverter]::ToUInt16($b, 20 + 32)
  $actualSlots = [int](($symOff - $relPtr) / 10)
  if ($mach -ne 0x8664 -or $nRel -ne $actualSlots) {
    throw "COFF ($mode) invalid: mach=0x$($mach.ToString('x')) nRel=$nRel actualSlots=$actualSlots"
  }
  $syms = @()
  for ($s = 0; $s -lt $nSym; $s++) {
    $so = [int]($symOff + $s * 18)
    $z = [BitConverter]::ToUInt32($b, $so)
    $snm = if ($z -eq 0) { Read-AsciiZ $b ($strOff + [int][BitConverter]::ToUInt32($b, $so + 4)) } else { [Text.Encoding]::ASCII.GetString($b, $so, 8).Trim([char]0) }
    if ($snm -eq '__imp_Unknown') { throw "COFF ($mode) contains __imp_Unknown" }
    $syms += $snm
  }
  $reqSyms = if ($mode -eq 'opt') {
    @('__imp_rs_add','__imp_rs_mul','__imp_QueryPerformanceCounter','rn_main')
  } else {
    @('__imp_rs_add','__imp_rs_mul','__imp_HeapAlloc','__imp_GetProcessHeap','__imp_HeapFree','rn_main')
  }
  foreach ($req in $reqSyms) {
    if ($syms -notcontains $req) { throw "COFF ($mode) missing expected symbol '$req'" }
  }
  Write-Output "PASS COFF native --emit-obj ($mode) nRel=$nRel symbols=$nSym unk=0"
  $passed++
}

# 3. Native line/col diagnostics on multiline r4 named errors
$rnE1 = Join-Path $tmp 'err_l5c3.rn'
[IO.File]::WriteAllText($rnE1, "r4 named`n:u`n  a=lit[1]`n  b=lit[2]`n  add(a,nope)`n", [Text.ASCIIEncoding]::new())
$prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$eo1 = (& .\runec.exe check $rnE1 2>&1) -join "`n"
$ec1 = $LASTEXITCODE
$ErrorActionPreference = $prevEap
$j1 = $eo1 | ConvertFrom-Json
if ($ec1 -eq 0 -or $j1.err.code -ne 'E_NAMED_UNKNOWN' -or $j1.err.line -ne 5 -or $j1.err.col -ne 3) {
  throw "Unexpected line/col diag: ec=$ec1 out=$eo1"
}
Write-Output "PASS diag E_NAMED_UNKNOWN line=$($j1.err.line) col=$($j1.err.col)"
$passed++

# 4. Extended let[x:?] type inference (not/bsh/mslice + gcall _)
$rnI = Join-Path $tmp 'infer_ext.rn'
$srcI = @'
r4 named cap[ffi]
gfn[keep:T] T:T ret(0) endgfn
:u
  a=lit[42]
  z=lit[0]
  t=eq(a,z)
  let[fl:?]=not(t)
  let[mb:?]=mnew(a)
  msetlen(mb,a)
  let[sh:?]=bsh(mb)
  let[sl:?]=mslice(sh,z,a)
  v=sel(fl,a,z)
  unb(sh)
  mfree(mb)
  gcall(keep,_,v)
'@
[IO.File]::WriteAllText($rnI, $srcI, [Text.ASCIIEncoding]::new())
foreach ($mode in @('def', 'opt')) {
  $exeI = Join-Path $tmp "infer_ext_$mode.exe"
  $iArgs = @('build', $rnI, '-o', $exeI, '--allow-cap=ffi')
  if ($mode -eq 'opt') { $iArgs += '--opt' }
  $io = (& .\runec.exe @iArgs 2>&1) -join "`n"
  if ($LASTEXITCODE -ne 0) { throw "infer_ext ($mode) build failed: $io" }
  & $exeI
  if ($LASTEXITCODE -ne 42) { throw "infer_ext ($mode) expected exit 42, got $LASTEXITCODE" }
  Write-Output "PASS extended let[x:?] inference ($mode) exit=42"
  $passed++
}

# 5-6. Zero-copy #[repr(C)] struct + sha2 preset reverse static link (def & --opt)
foreach ($mode in @('def', 'opt')) {
  $outExe = if ($mode -eq 'opt') { 'build/rust_static_repr_c_opt.exe' } else { 'build/rust_static_repr_c.exe' }
  $argsList = @('-NoProfile','-ExecutionPolicy','Bypass','-File','tools/rune_rust_static.ps1','-Manifest','examples/rust_static_repr_c/Rune.toml','-Output',$outExe,'-Offline')
  if ($mode -eq 'opt') { $argsList += '-Opt' }
  $res = (& powershell @argsList 2>&1) -join "`n"
  if ($LASTEXITCODE -ne 0) { throw "rust_static_repr_c ($mode) build failed: $res" }
  if ($res -notmatch '"mode":"single-pass-native-coff"') { throw "Expected single-pass-native-coff mode: $res" }
  & ".\$outExe"
  $ec = $LASTEXITCODE
  if ($ec -ne 42) { throw "rust_static_repr_c ($mode) expected exit 42, got $ec" }
  $imps = Assert-NoCustomDll $outExe
  Write-Output "PASS rust_static_repr_c + sha2 ($mode) exit=42 imports=[$imps]"
  $passed++
}

# 7. Live stdio JSON-RPC LSP test (initialize -> didOpen error -> didChange valid -> hover -> documentSymbol -> formatting -> shutdown -> exit)
$utf8 = [Text.UTF8Encoding]::new($false)
function Encode-LspMsg([hashtable]$Obj) {
  $body = $utf8.GetBytes(($Obj | ConvertTo-Json -Depth 10 -Compress))
  $hdr = [Text.Encoding]::ASCII.GetBytes("Content-Length: $($body.Length)`r`n`r`n")
  $all = New-Object byte[] ($hdr.Length + $body.Length)
  [Array]::Copy($hdr, 0, $all, 0, $hdr.Length)
  [Array]::Copy($body, 0, $all, $hdr.Length, $body.Length)
  return $all
}
function Read-LspReply([System.IO.Stream]$Stream) {
  $hb = New-Object System.Collections.Generic.List[byte]
  while ($true) {
    $x = $Stream.ReadByte()
    if ($x -lt 0) { return $null }
    $hb.Add([byte]$x)
    $c = $hb.Count
    if ($c -ge 4 -and $hb[$c-4] -eq 13 -and $hb[$c-3] -eq 10 -and $hb[$c-2] -eq 13 -and $hb[$c-1] -eq 10) { break }
  }
  $ht = [Text.Encoding]::ASCII.GetString($hb.ToArray())
  $cl = 0
  if ($ht -match 'Content-Length:\s*(\d+)') { $cl = [int]$Matches[1] }
  $buf = New-Object byte[] $cl
  $rd = 0
  while ($rd -lt $cl) {
    $n = $Stream.Read($buf, $rd, $cl - $rd)
    if ($n -le 0) { break }
    $rd += $n
  }
  return ($utf8.GetString($buf) | ConvertFrom-Json)
}

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = 'powershell.exe'
$psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File tools/rune_lsp.ps1'
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$proc = [System.Diagnostics.Process]::Start($psi)
try {
  $sin = $proc.StandardInput.BaseStream
  $sout = $proc.StandardOutput.BaseStream

  # initialize
  $m1 = Encode-LspMsg @{ jsonrpc='2.0'; id=1; method='initialize'; params=@{ processId=$PID; rootUri='file:///c:/'; capabilities=@{} } }
  $sin.Write($m1, 0, $m1.Length); $sin.Flush()
  $r1 = Read-LspReply $sout
  if (-not $r1.result.capabilities.hoverProvider -or -not $r1.result.capabilities.documentFormattingProvider) {
    throw "LSP initialize bad caps: $($r1 | ConvertTo-Json -Compress)"
  }

  # didOpen with multiline error (line 4 -> 0-based line 3)
  $badDoc = "r4 named`n:u`n  a=lit[1]`n  add(a,nope)`n"
  $m2 = Encode-LspMsg @{ jsonrpc='2.0'; method='textDocument/didOpen'; params=@{ textDocument=@{ uri='file:///test.rn'; languageId='runesys'; version=1; text=$badDoc } } }
  $sin.Write($m2, 0, $m2.Length); $sin.Flush()
  $r2 = Read-LspReply $sout
  if ($r2.method -ne 'textDocument/publishDiagnostics' -or $r2.params.diagnostics.Count -lt 1 -or $r2.params.diagnostics[0].range.start.line -ne 3) {
    throw "LSP didOpen diag mismatch: $($r2 | ConvertTo-Json -Depth 8 -Compress)"
  }

  # didChange to valid doc
  $okDoc = "r4 named cap[ffi] struct[C:Pkt:tag:1,val:8]`n:u`n  sz=ssize(Pkt)`n  m=mnew(sz)`n  mfree(m)`n  lit[42]`n"
  $m3 = Encode-LspMsg @{ jsonrpc='2.0'; method='textDocument/didChange'; params=@{ textDocument=@{ uri='file:///test.rn'; version=2 }; contentChanges=@(@{ text=$okDoc }) } }
  $sin.Write($m3, 0, $m3.Length); $sin.Flush()
  $r3 = Read-LspReply $sout
  if ($r3.method -ne 'textDocument/publishDiagnostics' -or $r3.params.diagnostics.Count -ne 0) {
    throw "LSP didChange expected 0 diags: $($r3 | ConvertTo-Json -Depth 8 -Compress)"
  }

  # hover on `mnew` (line 3, char 5)
  $m4 = Encode-LspMsg @{ jsonrpc='2.0'; id=2; method='textDocument/hover'; params=@{ textDocument=@{ uri='file:///test.rn' }; position=@{ line=3; character=5 } } }
  $sin.Write($m4, 0, $m4.Length); $sin.Flush()
  $r4 = Read-LspReply $sout
  if ($r4.result.contents.value -notmatch 'mnew') {
    throw "LSP hover failed: $($r4 | ConvertTo-Json -Depth 8 -Compress)"
  }

  # documentSymbol
  $m5 = Encode-LspMsg @{ jsonrpc='2.0'; id=3; method='textDocument/documentSymbol'; params=@{ textDocument=@{ uri='file:///test.rn' } } }
  $sin.Write($m5, 0, $m5.Length); $sin.Flush()
  $r5 = Read-LspReply $sout
  if (@($r5.result).Count -lt 1 -or @($r5.result | Where-Object { $_.name -eq 'struct Pkt' }).Count -lt 1) {
    throw "LSP documentSymbol failed: $($r5 | ConvertTo-Json -Depth 8 -Compress)"
  }

  # formatting
  $m6 = Encode-LspMsg @{ jsonrpc='2.0'; id=4; method='textDocument/formatting'; params=@{ textDocument=@{ uri='file:///test.rn' }; options=@{ tabSize=2; insertSpaces=$true } } }
  $sin.Write($m6, 0, $m6.Length); $sin.Flush()
  $r6 = Read-LspReply $sout
  if ($r6.result.Count -ne 1 -or $r6.result[0].newText -notmatch '^r4 ') {
    throw "LSP formatting failed: $($r6 | ConvertTo-Json -Depth 8 -Compress)"
  }

  # shutdown + exit
  $m7 = Encode-LspMsg @{ jsonrpc='2.0'; id=5; method='shutdown'; params=$null }
  $sin.Write($m7, 0, $m7.Length); $sin.Flush()
  $r7 = Read-LspReply $sout
  $m8 = Encode-LspMsg @{ jsonrpc='2.0'; method='exit' }
  $sin.Write($m8, 0, $m8.Length); $sin.Flush()
  $proc.WaitForExit(5000) | Out-Null
  if ($proc.ExitCode -ne 0) { throw "LSP exited with $($proc.ExitCode)" }
  Write-Output "PASS LSP stdio JSON-RPC (init/diag/hover/symbols/fmt/exit=0)"
  $passed++
} finally {
  if (-not $proc.HasExited) { $proc.Kill() }
}

Write-Output "P3_KERNEL_LSP_STATIC_TESTS_PASSED=$passed"
