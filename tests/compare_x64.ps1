param([string]$Compiler='.\runec.exe',[int]$Samples=11)
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if($Samples -lt 3 -or $Samples%2 -eq 0){throw 'Use an odd sample count >= 3'}
    $d="$pwd/bootstrap/out/cpu-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $d | Out-Null
    $src=Get-Content examples/x64_mix.rn -Raw
    $src -replace 'bare.*win64','' | Set-Content -Encoding ascii "$d/regular.rn"
    & $Compiler build examples/x64_mix.rn -o "$d/kernel.exe" | Out-Null
    if($LASTEXITCODE){throw 'kernel'}
    & $Compiler build "$d/regular.rn" --opt -o "$d/regular.exe" | Out-Null
    if($LASTEXITCODE){throw 'regular'}
    @"
fn main() {
    let mut state = 1u64;
    for i in 0..50_000_000u64 {
        let sum = state.wrapping_mul(1664525).wrapping_add(i);
        state = sum ^ (sum >> 16);
    }
    std::process::exit(state as i32)
}
"@ | rustc -C opt-level=3 -C target-cpu=native -C panic=abort - -o "$d/rust.exe"
    if($LASTEXITCODE){throw 'rustc'}
    & $Compiler build examples/x64_lanes.rn -o "$d/lanes.exe" | Out-Null
    if($LASTEXITCODE){throw 'lanes'}
    @"
use std::arch::x86_64::*;
fn main(){
    unsafe {
        let mut x = _mm_set_epi64x(2,1);
        let d = _mm_set_epi64x(69069,1664525);
        let mask = _mm_set_epi64x(987654321,123456789);
        for _ in 0..50_000_000 {
            x = _mm_xor_si128(_mm_add_epi64(x,d),mask);
        }
        let lo = _mm_cvtsi128_si64(x);
        let hi = _mm_cvtsi128_si64(_mm_srli_si128::<8>(x));
        std::process::exit((lo ^ hi) as i32)
    }
}
"@ | rustc -C opt-level=3 -C target-cpu=native -C panic=abort - -o "$d/rustlanes.exe"
    if($LASTEXITCODE){throw 'rustc lanes'}
    foreach($variant in 'update','simd'){
        & $Compiler build "examples/x64_$variant.rn" -o "$d/$variant.exe" | Out-Null
        if($LASTEXITCODE){throw $variant}
    }
    $times=@{kernel=@();regular=@();rust=@();lanes=@();rustlanes=@();update=@();simd=@()}
    $order=@('regular','kernel','update','rust','lanes','simd','rustlanes')
    for($i=0;$i -lt $Samples+2;$i++){
        for($j=0;$j -lt $order.Count;$j++){
            $name=$order[($j+$i)%$order.Count]
            $info=[Diagnostics.ProcessStartInfo]::new("$d/$name.exe")
            $info.UseShellExecute=$false
            $info.CreateNoWindow=$true
            $sw=[Diagnostics.Stopwatch]::StartNew()
            $p=[Diagnostics.Process]::Start($info)
            if(!$p.WaitForExit(8000)){$p.Kill();throw "$name timeout"}
            $sw.Stop()
            $want=if($name -like '*lanes' -or $name -eq 'simd'){1546770691}else{1313192498}
            if($p.ExitCode -ne $want){throw "$name result $($p.ExitCode)"}
            $p.Dispose()
            if($i -ge 2){$times[$name]+=[math]::Round($sw.Elapsed.TotalMilliseconds,3)}
        }
    }
    $report=[ordered]@{cpu=(Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString).ProcessorNameString;compiler=(Get-FileHash $Compiler).Hash;rustc=(rustc --version);iterations=50000000;scalar_exit=1313192498;lanes_exit=1546770691;samples=$Samples}
    foreach($name in $order){
        $report[$name]=@{median_ms=($times[$name]|Sort-Object)[($Samples-1)/2];ms=$times[$name];bytes=(Get-Item "$d/$name.exe").Length}
    }
    $report | ConvertTo-Json -Depth 5
} finally {Pop-Location}
