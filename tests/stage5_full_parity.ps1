$ErrorActionPreference = 'Stop'

function Get-PEInfo([string]$Path) {
  $bytes = [System.IO.File]::ReadAllBytes($Path)
  $peOff = [System.BitConverter]::ToInt32($bytes, 0x3C)
  $chars = [System.BitConverter]::ToUInt16($bytes, $peOff + 22)
  $optOff = $peOff + 24
  $magic = [System.BitConverter]::ToUInt16($bytes, $optOff)
  if ($magic -ne 0x20B) { throw "Not PE32+: $Path" }
  $impRva = [System.BitConverter]::ToUInt32($bytes, $optOff + 120)
  $numSec = [System.BitConverter]::ToUInt16($bytes, $peOff + 6)
  $optSz = [System.BitConverter]::ToUInt16($bytes, $peOff + 20)
  $secOff = $optOff + $optSz
  $rvaToOff = {
    param([uint32]$rva)
    for ($i = 0; $i -lt $numSec; $i++) {
      $s = $secOff + $i * 40
      $va = [System.BitConverter]::ToUInt32($bytes, $s + 12)
      $vs = [System.BitConverter]::ToUInt32($bytes, $s + 8)
      $raw = [System.BitConverter]::ToUInt32($bytes, $s + 20)
      $rsz = [System.BitConverter]::ToUInt32($bytes, $s + 16)
      $span = [Math]::Max($vs, $rsz)
      if ($rva -ge $va -and $rva -lt ($va + $span)) {
        return [int]($raw + ($rva - $va))
      }
    }
    throw "Unmapped RVA $rva in $Path"
  }
  $dlls = @()
  if ($impRva -ne 0) {
    $off = & $rvaToOff $impRva
    while ($true) {
      $nameRva = [System.BitConverter]::ToUInt32($bytes, $off + 12)
      if ($nameRva -eq 0) { break }
      $nOff = & $rvaToOff $nameRva
      $end = $nOff
      while ($bytes[$end] -ne 0) { $end++ }
      $dlls += [System.Text.Encoding]::ASCII.GetString($bytes, $nOff, $end - $nOff)
      $off += 20
    }
  }
  $uniq = @($dlls | ForEach-Object { ([string]$_).ToUpper() } | Sort-Object -Unique)
  return ($uniq -join ',')
}

function Assert-Imports([string]$Path, [string[]]$Expected) {
  $got = Get-PEInfo $Path
  $expStr = ($Expected | ForEach-Object { $_.ToUpper() } | Sort-Object -Unique) -join ','
  if ($got -ne $expStr) {
    throw "PE import check failed for ${Path}: got [$got], expected [$expStr]"
  }
  return $got
}

New-Item -ItemType Directory -Force build | Out-Null
$passed = 0

# 1. Check all 4 Stage 5 std modules
$mods = @(
  'stage5_macro_rules',
  'stage5_hir_advanced',
  'stage5_remote_resolver',
  'stage5_libstd_full'
)
foreach ($m in $mods) {
  $out = .\runec.exe check "std/$m.rn" --allow-cap=ffi,io,cli,fs.r,fs.w
  if ($LASTEXITCODE -ne 0) { throw "check failed for std/$m.rn: $out" }
  Write-Output "PASS CHECK std/$m.rn -> $out"
  $passed++
}

# 2. Stage 5 advanced Rust driver (macro_rules + generics + trait/impl + closure lift + ? + async)
$drv = "build/rune_stage5_driver.exe"
$bd = .\runec.exe build tools/rune_stage5_driver.rn -o $drv --allow-cap=ffi,io
if ($LASTEXITCODE -ne 0) { throw "driver5 build failed: $bd" }
$impD = Assert-Imports $drv @('KERNEL32.DLL')
Write-Output "PASS BUILD $drv imports=[$impD]"
$passed++

if (Test-Path build/s5_adv_app.exe) { Remove-Item -Force build/s5_adv_app.exe }
& ".\$drv"
if ($LASTEXITCODE -ne 0) { throw "driver5 run failed: exit=$LASTEXITCODE" }
& ".\build\s5_adv_app.exe"
if ($LASTEXITCODE -ne 42) { throw "s5_adv_app (default) run failed: exit=$LASTEXITCODE" }
$impA = Assert-Imports "build/s5_adv_app.exe" @('KERNEL32.DLL')
Write-Output "PASS S5_ADV_APP (default) exit=42 imports=[$impA]"
$passed++

$bo = .\runec.exe build build/s5_adv_gen.rn -o build/s5_adv_app_opt.exe --opt --allow-cap=ffi
if ($LASTEXITCODE -ne 0) { throw "s5_adv_app (opt) build failed: $bo" }
& ".\build\s5_adv_app_opt.exe"
if ($LASTEXITCODE -ne 42) { throw "s5_adv_app (opt) run failed: exit=$LASTEXITCODE" }
$impAo = Assert-Imports "build/s5_adv_app_opt.exe" @('KERNEL32.DLL')
Write-Output "PASS S5_ADV_APP (opt) exit=42 imports=[$impAo]"
$passed++

# 3. Remote backtracking resolver + sparse index HTTP + 64-module libstd core runtime
foreach ($mode in @('default','opt')) {
  $exe = if ($mode -eq 'opt') { 'build/stage5_resolver_libstd_verify_opt.exe' } else { 'build/stage5_resolver_libstd_verify.exe' }
  if ($mode -eq 'opt') {
    $bv = .\runec.exe build examples/stage5_resolver_libstd_verify.rn -o $exe --opt --allow-cap=ffi
  } else {
    $bv = .\runec.exe build examples/stage5_resolver_libstd_verify.rn -o $exe --allow-cap=ffi
  }
  if ($LASTEXITCODE -ne 0) { throw "resolver/libstd build ($mode) failed: $bv" }
  & ".\$exe"
  if ($LASTEXITCODE -ne 42) { throw "resolver/libstd run ($mode) failed: exit=$LASTEXITCODE" }
  $impR = Assert-Imports $exe @('KERNEL32.DLL','WS2_32.DLL')
  Write-Output "PASS RESOLVER_LIBSTD ($mode) exit=42 imports=[$impR]"
  $passed++
}

Write-Output "STAGE5_FULL_PARITY_TESTS_PASSED=$passed"
