$ErrorActionPreference = 'Stop'
$passed = 0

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
      $no = & $rvaToOff $nameRva
      $ne = $no
      while ($bytes[$ne] -ne 0) { $ne++ }
      $dlls += [Text.Encoding]::ASCII.GetString($bytes, $no, $ne - $no).ToUpperInvariant()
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

New-Item -ItemType Directory -Force build | Out-Null

# 1-2: Zero-Rust-code preset mode (serde + serde_json + regex + rayon), default & --opt
foreach ($mode in @('def', 'opt')) {
  $outExe = if ($mode -eq 'opt') { 'build/rust_static_eco_opt.exe' } else { 'build/rust_static_eco.exe' }
  $argsList = @('-NoProfile','-ExecutionPolicy','Bypass','-File','tools/rune_rust_static.ps1','-Manifest','examples/rust_static_eco/Rune.toml','-Output',$outExe,'-Offline')
  if ($mode -eq 'opt') { $argsList += '-Opt' }
  $res = (& powershell @argsList 2>&1) -join "`n"
  if ($LASTEXITCODE -ne 0) { throw "rust_static_eco ($mode) build failed: $res" }
  & ".\$outExe"
  $ec = $LASTEXITCODE
  if ($ec -ne 42) { throw "rust_static_eco ($mode) expected exit 42, got $ec" }
  $imps = Assert-NoCustomDll $outExe
  Write-Output "PASS rust_static_eco ($mode) exit=42 imports=[$imps]"
  $passed++
}

# 3-4: Custom Rust bridge + mixed kernel32 + std/stage5_libstd_full (halloc/hfree + QPC) + 5-arg stack call
foreach ($mode in @('def', 'opt')) {
  $outExe = if ($mode -eq 'opt') { 'build/rust_static_custom_opt.exe' } else { 'build/rust_static_custom.exe' }
  $argsList = @('-NoProfile','-ExecutionPolicy','Bypass','-File','tools/rune_rust_static.ps1','-Manifest','examples/rust_static_custom/Rune.toml','-Output',$outExe,'-Offline')
  if ($mode -eq 'opt') { $argsList += '-Opt' }
  $res = (& powershell @argsList 2>&1) -join "`n"
  if ($LASTEXITCODE -ne 0) { throw "rust_static_custom ($mode) build failed: $res" }
  & ".\$outExe"
  $ec = $LASTEXITCODE
  if ($ec -ne 42) { throw "rust_static_custom ($mode) expected exit 42, got $ec" }
  $imps = Assert-NoCustomDll $outExe
  Write-Output "PASS rust_static_custom ($mode) exit=42 imports=[$imps]"
  $passed++
}

# 5: Negative test - missing Rust export must be rejected before Cargo runs
$negDir = Join-Path $env:TEMP 'rs_static_neg'
New-Item -ItemType Directory -Force (Join-Path $negDir 'src') | Out-Null
$negToml = @'
[package]
name = "rust_static_neg"
entry = "src/main.rn"
capabilities = "ffi"

[rust-crates]
serde_json = "=1.0.157"

[rust-bridge]
presets = ["serde_json"]
'@
[IO.File]::WriteAllText((Join-Path $negDir 'Rune.toml'), $negToml, [System.Text.ASCIIEncoding]::new())
[IO.File]::WriteAllText((Join-Path $negDir 'src/main.rn'), "r4 named cap[ffi] ext[rust:rs_missing_symbol]`n:u xcall(0)", [System.Text.ASCIIEncoding]::new())
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$negOut = (& powershell -NoProfile -ExecutionPolicy Bypass -File tools/rune_rust_static.ps1 -Manifest (Join-Path $negDir 'Rune.toml') -WorkDir (Join-Path $negDir 'work') -Output (Join-Path $negDir 'neg.exe') -Offline 2>&1) -join "`n"
$negEc = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($negEc -eq 0 -or $negOut -notmatch 'E_RUST_SYMBOL_MISSING') {
  throw "Expected E_RUST_SYMBOL_MISSING for negative test, got exit=$negEc out=$negOut"
}
Write-Output "PASS reject missing rust symbol -> E_RUST_SYMBOL_MISSING"
$passed++

Write-Output "RUST_STATIC_LINK_TESTS_PASSED=$passed"
