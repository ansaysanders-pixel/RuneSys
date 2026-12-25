$ErrorActionPreference = 'Stop'

function Get-PEImports([string]$ExePath) {
  $bytes = [System.IO.File]::ReadAllBytes($ExePath)
  $peOff = [System.BitConverter]::ToInt32($bytes, 0x3C)
  $optOff = $peOff + 24
  $magic = [System.BitConverter]::ToUInt16($bytes, $optOff)
  if ($magic -ne 0x20B) { throw "Not PE32+: $ExePath" }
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
    throw "Unmapped RVA $rva in $ExePath"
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
  return $dlls
}

$passed = 0
$modules = @(
  'subsys1_syntax_macro',
  'subsys2_type_trait',
  'subsys3_borrow_nll',
  'subsys4_procmacro_buildrs',
  'subsys5_std_runtime',
  'subsys6_layout_ssa'
)

foreach ($m in $modules) {
  $out = .\runec.exe check "std/$m.rn" --allow-cap=ffi,io,cli,fs.r,fs.w
  if ($LASTEXITCODE -ne 0) { throw "check failed for std/$m.rn: $out" }
  Write-Output "PASS CHECK std/$m.rn -> $out"
  $passed++
}

$examples = @(
  's1_syntax_macro_native',
  's2_type_trait_native',
  's3_borrow_nll_native',
  's4_procmacro_buildrs_native',
  's5_std_runtime_native',
  's6_layout_ssa_native',
  'subsystems_all6_native'
)

New-Item -ItemType Directory -Force build | Out-Null
foreach ($ex in $examples) {
  foreach ($mode in @('default','opt')) {
    $exe = if ($mode -eq 'opt') { "build/${ex}_opt.exe" } else { "build/${ex}.exe" }
    if ($mode -eq 'opt') {
      $b = .\runec.exe build "examples/${ex}.rn" -o $exe --opt --allow-cap=ffi
    } else {
      $b = .\runec.exe build "examples/${ex}.rn" -o $exe --allow-cap=ffi
    }
    if ($LASTEXITCODE -ne 0) { throw "build failed ($mode) for ${ex}: $b" }
    & ".\$exe"
    if ($LASTEXITCODE -ne 42) { throw "run failed ($mode) for ${ex}: exit=$LASTEXITCODE (expected 42)" }
    $dlls = @(Get-PEImports $exe)
    $uniq = @($dlls | ForEach-Object { ([string]$_).ToUpper() } | Sort-Object -Unique)
    $dllList = ($uniq -join ',')
    if ($uniq.Count -ne 1 -or $uniq[0] -ne 'KERNEL32.DLL') {
      throw "PE import check failed for ${exe}: [$dllList]"
    }
    Write-Output "PASS RUN $ex ($mode) exit=42 imports=[$dllList]"
    $passed++
  }
}

Write-Output "SUBSYSTEMS_NATIVE_TESTS_PASSED=$passed"
