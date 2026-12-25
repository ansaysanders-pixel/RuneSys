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
    Imports = $uniq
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

# 1. Check all 5 Stage 1-3 std modules
$mods = @(
  'stage1_rs_compiler',
  'stage1_rs_codegen',
  'stage2_eco_host',
  'stage3_core_runtime',
  'stage3_eco_crates'
)
foreach ($m in $mods) {
  $out = .\runec.exe check "std/$m.rn" --allow-cap=ffi,io,cli,fs.r,fs.w
  if ($LASTEXITCODE -ne 0) { throw "check failed for std/$m.rn: $out" }
  Write-Output "PASS CHECK std/$m.rn -> $out"
  $passed++
}

# 2. Stage 1: Zero-C++ pure RuneSys Rust crate compiler driver
$drvExe = "build/rune_rs_driver.exe"
$b = .\runec.exe build tools/rune_rs_driver.rn -o $drvExe --allow-cap=ffi,io,cli,fs.r,fs.w
if ($LASTEXITCODE -ne 0) { throw "driver build failed: $b" }
$imp = Assert-Imports $drvExe @('KERNEL32.DLL')
Write-Output "PASS BUILD $drvExe imports=[$imp]"
$passed++

$crates = @(
  @{ Name = 's1_fnv_crc'; Dir = 'examples/crates_io_demo/fnv_crc_crate' },
  @{ Name = 's1_nostd'; Dir = 'examples/stage1_nostd_crate' }
)
foreach ($c in $crates) {
  $genRn = "build/$($c.Name)_gen.rn"
  $outExe = "build/$($c.Name)_app.exe"
  $optExe = "build/$($c.Name)_app_opt.exe"
  & ".\$drvExe" $c.Dir $genRn $outExe
  if ($LASTEXITCODE -ne 0) { throw "Stage 1 driver failed on $($c.Dir): exit=$LASTEXITCODE" }
  & ".\$outExe"
  if ($LASTEXITCODE -ne 42) { throw "Stage 1 default run failed ($($c.Name)): exit=$LASTEXITCODE" }
  $impD = Assert-Imports $outExe @('KERNEL32.DLL')
  Write-Output "PASS STAGE1 $($c.Name) (default) exit=42 imports=[$impD]"
  $passed++

  $bo = .\runec.exe build $genRn -o $optExe --opt --allow-cap=ffi
  if ($LASTEXITCODE -ne 0) { throw "Stage 1 opt build failed ($($c.Name)): $bo" }
  & ".\$optExe"
  if ($LASTEXITCODE -ne 42) { throw "Stage 1 opt run failed ($($c.Name)): exit=$LASTEXITCODE" }
  $impO = Assert-Imports $optExe @('KERNEL32.DLL')
  Write-Output "PASS STAGE1 $($c.Name) (opt) exit=42 imports=[$impO]"
  $passed++
}

# 3. Stage 2: build.rs subprocess + dynamic proc-macro DLL + COFF .lib relocator/executor
$pmDll = "build/s2_procmacro_plugin.dll"
$bd = .\runec.exe build examples/stage2_procmacro_dll.rn -o $pmDll --dll --allow-cap=ffi
if ($LASTEXITCODE -ne 0) { throw "Stage 2 DLL build failed: $bd" }
$impDll = Assert-Imports $pmDll @('KERNEL32.DLL') $true
Write-Output "PASS STAGE2 DLL $pmDll (PE32+ DLL) imports=[$impDll]"
$passed++

$bsExe = "build/s2_build_script.exe"
$bb = .\runec.exe build examples/stage2_build_script.rn -o $bsExe --allow-cap=ffi,io
if ($LASTEXITCODE -ne 0) { throw "Stage 2 build_script build failed: $bb" }
$impBs = Assert-Imports $bsExe @('KERNEL32.DLL')
Write-Output "PASS STAGE2 BUILD_SCRIPT $bsExe imports=[$impBs]"
$passed++

foreach ($mode in @('default','opt')) {
  $exe = if ($mode -eq 'opt') { 'build/stage2_eco_verify_opt.exe' } else { 'build/stage2_eco_verify.exe' }
  if ($mode -eq 'opt') {
    $be = .\runec.exe build examples/stage2_eco_verify.rn -o $exe --opt --allow-cap=ffi
  } else {
    $be = .\runec.exe build examples/stage2_eco_verify.rn -o $exe --allow-cap=ffi
  }
  if ($LASTEXITCODE -ne 0) { throw "Stage 2 verify build ($mode) failed: $be" }
  & ".\$exe"
  if ($LASTEXITCODE -ne 42) { throw "Stage 2 verify run ($mode) failed: exit=$LASTEXITCODE" }
  $impV = Assert-Imports $exe @('KERNEL32.DLL')
  Write-Output "PASS STAGE2 VERIFY ($mode) exit=42 imports=[$impV]"
  $passed++
}

# 4. Stage 3A: HashMap/BTree/UTF-8/Pin async/Win32 IOCP/AVX2
foreach ($mode in @('default','opt')) {
  $exe = if ($mode -eq 'opt') { 'build/stage3_core_iocp_avx2_opt.exe' } else { 'build/stage3_core_iocp_avx2.exe' }
  if ($mode -eq 'opt') {
    $b3a = .\runec.exe build examples/stage3_core_iocp_avx2.rn -o $exe --opt --allow-cap=ffi
  } else {
    $b3a = .\runec.exe build examples/stage3_core_iocp_avx2.rn -o $exe --allow-cap=ffi
  }
  if ($LASTEXITCODE -ne 0) { throw "Stage 3A build ($mode) failed: $b3a" }
  & ".\$exe"
  if ($LASTEXITCODE -ne 42) { throw "Stage 3A run ($mode) failed: exit=$LASTEXITCODE" }
  $imp3a = Assert-Imports $exe @('KERNEL32.DLL')
  Write-Output "PASS STAGE3A CORE_IOCP_AVX2 ($mode) exit=42 imports=[$imp3a]"
  $passed++
}

# 5. Stage 3B: serde_json / regex / rayon / tokio+reqwest WinSock2 loopback
foreach ($mode in @('default','opt')) {
  $exe = if ($mode -eq 'opt') { 'build/stage3_eco_apps_native_opt.exe' } else { 'build/stage3_eco_apps_native.exe' }
  if ($mode -eq 'opt') {
    $b3b = .\runec.exe build examples/stage3_eco_apps_native.rn -o $exe --opt --allow-cap=ffi
  } else {
    $b3b = .\runec.exe build examples/stage3_eco_apps_native.rn -o $exe --allow-cap=ffi
  }
  if ($LASTEXITCODE -ne 0) { throw "Stage 3B build ($mode) failed: $b3b" }
  & ".\$exe"
  if ($LASTEXITCODE -ne 42) { throw "Stage 3B run ($mode) failed: exit=$LASTEXITCODE" }
  $imp3b = Assert-Imports $exe @('KERNEL32.DLL','WS2_32.DLL')
  Write-Output "PASS STAGE3B ECO_APPS_NATIVE ($mode) exit=42 imports=[$imp3b]"
  $passed++
}

Write-Output "STAGES123_NATIVE_TESTS_PASSED=$passed"
