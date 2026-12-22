param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $d='bootstrap/out/wide-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $d | Out-Null
    $count=0
    $fmt=& $Compiler fmt tools/wideint.named.rn --allow-cap=ffi
    if($LASTEXITCODE -or $fmt -cne ((Get-Content std/wideint.rn) -join ' ').Trim()){throw 'wideint module does not match named source'}
    foreach($mode in 'default','opt'){
        $flags=@()
        if($mode -eq 'opt'){$flags+='--opt'}
        $exe="$d/$mode.exe"
        $report=& $Compiler build tests/wide_diff.rn -o $exe --allow-cap=cli,io,ffi,fs.r @flags
        if($LASTEXITCODE){throw $report}
        $random=[Random]::new(4201)
        foreach($n in 4,8,16,32,48,64,128,256,512){
            $bits=8*$n
            $mod=[bigint]::Pow(2,$bits)
            $mask=$mod-1
            foreach($s in 0,1,31,32,63,127,255){
                $first=[byte[]]::new($n+1)
                $second=[byte[]]::new($n+1)
                $random.NextBytes($first)
                $random.NextBytes($second)
                $first[$n]=$second[$n]=0
                if($s -eq 0){for($j=0;$j -lt $n;$j++){$first[$j]=255;$second[$j]=0};$second[0]=1}
                if($s -eq 1){for($j=1;$j -lt $n;$j++){$second[$j]=0};$second[0]=17}
                $x=[bigint]::new($first)
                $y=[bigint]::new($second)
                if($y -eq 0){throw 'bad test'}
                $signed=if($x -ge ($mod -shr 1)){$x-$mod}else{$x}
                $shift=$s%$bits
                $expected=@(($x+$y),($x-$y),($x*$y),($x -band $y),($x -bor $y),($x -bxor $y),($mask -bxor $x),($x -shl $s),($x -shr $s),($signed -shr $s),[bigint]::Divide($x,$y),($x%$y),(-$x),(($x -shl $shift) -bor ($x -shr ($bits-$shift))),(($x -shr $shift) -bor ($x -shl ($bits-$shift))))
                $inputPath="$d/in.bin"
                [IO.File]::WriteAllBytes("$pwd/$inputPath",[byte[]]($first[0..($n-1)]+$second[0..($n-1)]+@($s)))
                $psi=[Diagnostics.ProcessStartInfo]::new("$pwd/$exe",$inputPath)
                $psi.UseShellExecute=$false
                $psi.CreateNoWindow=$true
                $psi.RedirectStandardOutput=$true
                $p=[Diagnostics.Process]::Start($psi)
                $buf=[IO.MemoryStream]::new()
                $copy=$p.StandardOutput.BaseStream.CopyToAsync($buf)
                if(!$p.WaitForExit(12000)){$p.Kill();throw "$mode timeout"}
                $copy.GetAwaiter().GetResult()|Out-Null
                $actual=$buf.ToArray()
                if($p.ExitCode -or $actual.Length -ne 15*$n){throw "$mode width $bits exit $($p.ExitCode) bytes $($actual.Length)"}
                $p.Dispose()
                $buf.Dispose()
                for($j=0;$j -lt 15;$j++){
                    $v=[byte[]]::new($n+1)
                    [Array]::Copy($actual,($n*$j),$v,0,$n)
                    $got=[bigint]::new($v)
                    $want=$expected[$j] -band $mask
                    if($got -ne $want){throw "$mode width=$bits shift=$s op=$j want=$want got=$got"}
                    $count++
                }
            }
        }
    }
    "PASS $count full-width differential outputs"
} finally { Pop-Location }
