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
  return [PSCustomObject]@{
    IsDll = (($chars -band 0x2000) -ne 0)
    ImportStr = ($uniq -join ',')
  }
}

function Assert-Imports([string]$Path, [string[]]$Expected, [bool]$ExpectDll = $false) {
  $info = Get-PEInfo $Path
  if ($ExpectDll -and -not $info.IsDll) { throw "Expected PE32+ DLL flag: $Path" }
  $expStr = ($Expected | ForEach-Object { $_.ToUpper() } | Sort-Object -Unique) -join ','
  if ($info.ImportStr -ne $expStr) {
    throw "PE import check failed for ${Path}: got [$($info.ImportStr)], expected [$expStr]"
  }
  return $info.ImportStr
}

New-Item -ItemType Directory -Force build | Out-Null
$passed = 0

# 1. Check all 6 Stage 4 std modules
$mods = @(
  'stage4_rust_abi',
  'stage4_std_traits',
  'stage4_procmacro_hyg',
  'stage4_cargo_proto',
  'stage4_rust_prep',
  'stage4_rust_hir'
)
foreach ($m in $mods) {
  $out = .\runec.exe check "std/$m.rn" --allow-cap=ffi,io,cli,fs.r,fs.w
  if ($LASTEXITCODE -ne 0) { throw "check failed for std/$m.rn: $out" }
  Write-Output "PASS CHECK std/$m.rn -> $out"
  $passed++
}

# 2. Build proc-macro v2 DLL (PE32+ DLL flag 0x2000)
$dll = "build/s4_procmacro_v2.dll"
$bd = .\runec.exe build examples/stage4_procmacro_v2_dll.rn -o $dll --dll --allow-cap=ffi
if ($LASTEXITCODE -ne 0) { throw "s4_procmacro_v2.dll build failed: $bd" }
$impD = Assert-Imports $dll @('KERNEL32.DLL') $true
Write-Output "PASS DLL $dll (PE32+ DLL) imports=[$impD]"
$passed++

# 3. Build dep build.rs native executable
$brs = "build/s4_dep_build_rs.exe"
$bb = .\runec.exe build examples/stage4_dep_build_rs.rn -o $brs --allow-cap=ffi,io
if ($LASTEXITCODE -ne 0) { throw "s4_dep_build_rs.exe build failed: $bb" }
$impB = Assert-Imports $brs @('KERNEL32.DLL')
Write-Output "PASS BUILD $brs imports=[$impB]"
$passed++

# 4. Pillars 2/3/4 verification app (default + --opt)
foreach ($mode in @('default','opt')) {
  $exe = if ($mode -eq 'opt') { 'build/stage4_abi_traits_hyg_verify_opt.exe' } else { 'build/stage4_abi_traits_hyg_verify.exe' }
  if ($mode -eq 'opt') {
    $bv = .\runec.exe build examples/stage4_abi_traits_hyg_verify.rn -o $exe --opt --allow-cap=ffi
  } else {
    $bv = .\runec.exe build examples/stage4_abi_traits_hyg_verify.rn -o $exe --allow-cap=ffi
  }
  if ($LASTEXITCODE -ne 0) { throw "verify build ($mode) failed: $bv" }
  & ".\$exe"
  if ($LASTEXITCODE -ne 42) { throw "verify run ($mode) failed: exit=$LASTEXITCODE" }
  $impV = Assert-Imports $exe @('KERNEL32.DLL')
  Write-Output "PASS VERIFY ABI_TRAITS_HYG ($mode) exit=42 imports=[$impV]"
  $passed++
}

# 5. Multi-crate plug-and-play Cargo driver + generated app (default + --opt)
$drv = "build/rune_cargo_plugplay.exe"
$bdr = .\runec.exe build tools/rune_cargo_plugplay.rn -o $drv --allow-cap=ffi,io,cli
if ($LASTEXITCODE -ne 0) { throw "plugplay driver build failed: $bdr" }
$impDrv = Assert-Imports $drv @('KERNEL32.DLL')
Write-Output "PASS BUILD $drv imports=[$impDrv]"
$passed++

if (Test-Path build/s4_plugplay_app.exe) { Remove-Item -Force build/s4_plugplay_app.exe }
& ".\$drv"
if ($LASTEXITCODE -ne 0) { throw "plugplay driver run failed: exit=$LASTEXITCODE" }
& ".\build\s4_plugplay_app.exe"
if ($LASTEXITCODE -ne 42) { throw "plugplay app (default) run failed: exit=$LASTEXITCODE" }
$impA = Assert-Imports "build/s4_plugplay_app.exe" @('KERNEL32.DLL')
Write-Output "PASS PLUGPLAY APP (default) exit=42 imports=[$impA]"
$passed++

$bo = .\runec.exe build build/s4_plugplay_gen.rn -o build/s4_plugplay_app_opt.exe --opt --allow-cap=ffi
if ($LASTEXITCODE -ne 0) { throw "plugplay app (opt) build failed: $bo" }
& ".\build\s4_plugplay_app_opt.exe"
if ($LASTEXITCODE -ne 42) { throw "plugplay app (opt) run failed: exit=$LASTEXITCODE" }
$impAo = Assert-Imports "build/s4_plugplay_app_opt.exe" @('KERNEL32.DLL')
Write-Output "PASS PLUGPLAY APP (opt) exit=42 imports=[$impAo]"
$passed++

Write-Output "STAGE4_PLUGPLAY_TESTS_PASSED=$passed"
