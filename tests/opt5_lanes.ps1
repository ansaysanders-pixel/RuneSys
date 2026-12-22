param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try{
    $d='bootstrap/out/lanes-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    function Test-Lanes($tag,$src,[byte[]]$expected){
        Set-Content "$d/$tag.rn" $src -Encoding ascii
        foreach($o in 0,1){
            $flags=@()
            if($o){$flags+='--opt'}
            $exe="$d/$tag$o.exe"
            $report=& $Compiler build "$d/$tag.rn" -o $exe --allow-cap=io @flags
            if($LASTEXITCODE){throw "$tag $report"}
            $info=[Diagnostics.ProcessStartInfo]::new("$pwd/$exe")
            $info.UseShellExecute=$false
            $info.CreateNoWindow=$true
            $info.RedirectStandardOutput=$true
            $p=[Diagnostics.Process]::Start($info)
            $stream=[IO.MemoryStream]::new()
            $task=$p.StandardOutput.BaseStream.CopyToAsync($stream)
            if(!$p.WaitForExit(4000)){$p.Kill();throw "$tag timeout"}
            $task.GetAwaiter().GetResult()|Out-Null
            $actual=$stream.ToArray()
            if($p.ExitCode -or $actual.Length -ne $expected.Length){throw "$tag $o exit $($p.ExitCode) size $($actual.Length)"}
            for($i=0;$i -lt $expected.Length;$i++){
                if($expected[$i] -ne $actual[$i]){throw "$tag $o byte $i expected $($expected[$i]) got $($actual[$i])"}
            }
            $p.Dispose()
            $stream.Dispose()
        }
        Write-Host "PASS $tag $($expected.Length) bytes (default + opt)"
    }
    foreach($width in 4,8){
        $w=if($width -eq 4){'d'}else{'q'}
        $mask=([bigint]1 -shl (8*$width))-1
        foreach($stride in 1,2,3,7){
            $n=37
            $slots=$n*$stride+3
            $size=$slots*$width
            $expected=[byte[]]::new($size)
            $x=[bigint]::Parse('17461892410534182357')
            $y=[bigint]::Parse('14376423976396157217')
            $sentinel=1521134299
            for($i=0;$i -lt $slots;$i++){
                $val=[bigint]$sentinel
                if($i -ge 2 -and ($i-2)%$stride -eq 0 -and ($i-2)/$stride -lt $n){
                    $val=((($x+$i)*$y)+$x) -band $mask
                }
                $bytes=[BitConverter]::GetBytes([uint64]$val)
                [Array]::Copy($bytes,0,$expected,($i*$width),$width)
            }
            $src="r4 named cap[io] :u n=lit[$n] capn=lit[$slots] sz=lit[$size] step=lit[$stride] z=lit[0] one=lit[1] offset=lit[2]
                base=lit[$x] factor=lit[$y] pad=lit[$sentinel] a=mnew(sz) msetlen(a,sz) b=mnew(sz) msetlen(b,sz)
                c=cell(z) loop j=load(c) test=lt(j,capn) brf(test) v=add(j,base) mset$w(a,j,v) mset$w(b,j,pad)
                more=add(j,one) store(c,more) end
                store(c,z) loop k=load(c) run=lt(k,n) brf(run) pos=mul(k,step) idx=add(pos,offset)
                value=mget$w(a,idx) prod=mul(value,factor) val=add(prod,base) mset$w(b,idx,val)
                next=add(k,one) store(c,next) end data=mslice(b,z,sz) out(data) lit[0]"
            Test-Lanes "lanes-$w-$stride" $src $expected
        }
        # Forward dependency. Vector reads must not observe stale neighbours.
        $expected=[byte[]]::new(38*$width)
        for($i=0;$i -lt 38;$i++){$expected[$i*$width]=$i}
        $src="r4 named cap[io] :u n=lit[37] z=lit[0] one=lit[1] sz=lit[$($expected.Length)] a=mnew(sz) msetlen(a,sz) mset$w(a,z,z)
            c=cell(z) loop j=load(c) test=lt(j,n) brf(test) prev=mget$w(a,j) next=add(j,one) val=add(prev,one)
            mset$w(a,next,val) store(c,next) end data=mslice(a,z,sz) out(data) lit[0]"
        Test-Lanes "dependent-$w" $src $expected
    }
}finally{Pop-Location}
