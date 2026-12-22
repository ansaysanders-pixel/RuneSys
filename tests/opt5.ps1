param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try{
$d='bootstrap/out/opt5-'+[guid]::NewGuid().ToString('N')
New-Item -ItemType Directory -Path $d | Out-Null
function Test-Loop($name,$source,$answer,[string]$marker=''){
    $path="$d/$name.rn"
    Set-Content $path $source -Encoding ascii
    foreach($o in 0,1){
        $exe="$d/$name$o.exe"
        $opts=@()
        if($o){$opts+='--opt'}
        $json=& $Compiler build $path -o $exe @opts
        if($LASTEXITCODE){throw "$name $json"}
        $info=[Diagnostics.ProcessStartInfo]::new("$pwd/$exe")
        $info.UseShellExecute=$false
        $info.CreateNoWindow=$true
        $p=[Diagnostics.Process]::Start($info)
        if(!$p.WaitForExit(4000)){$p.Kill();throw "$name timeout"}
        if($p.ExitCode -ne $answer){throw "$name $o expected $answer got $($p.ExitCode)"}
        $hex=[BitConverter]::ToString([IO.File]::ReadAllBytes("$pwd/$exe")).Replace('-','')
        if($o -and $marker -and $hex -notmatch $marker){throw "$name missing $marker"}
    }
    Write-Host "PASS $name ($answer)"
}
foreach($case in @(@('u64',10700),@('u32',16068),@('strf64',300),@('stru64',325),@('f64st',9900),@('lto',22))){
    Test-Loop $case[0] (Get-Content "tests/opt5/$($case[0]).rn" -Raw) $case[1]
}
Test-Loop 'lto_else' 'r4 use[tests/opt5/mod_b.rn] :u lit[0] mcall030' 3
foreach($n in 0,1,3,4,7,8,9,31,103){
    $src="r4 named :u n=lit[$n] z=lit[0] one=lit[1] sz=lit[420] high=lit[4294967295] bits=lit[32]
    a=mnew(sz) msetlen(a,sz) i=cell(z)
    loop j=load(i) c=lt(j,n) brf(c) msetd(a,j,high) inc=add(j,one) store(i,inc) end
    acc=cell(z) store(i,z)
    loop k=load(i) b=lt(k,n) brf(b) v=mgetd(a,k) av=load(acc) nv=add(av,v) store(acc,nv) next=add(k,one) store(i,next) end
    sum=load(acc) shr(sum,bits)"
    # Four strided dwords are packed in XMM15 and zero-extended to four qwords.
    Test-Loop "carry$n" $src ([math]::Max(0,($n-1))) 'c441796e38c40301223c08014f8d0448c44301223802c40301223c0803c4(c2|42)7d35'
}
foreach($w in 'd','q'){
    foreach($stride in 2,3,5,9){
        $src="r4 named :u n=lit[31] s=lit[$stride] z=lit[0] one=lit[1] sz=lit[2240]
        a=mnew(sz) msetlen(a,sz) i=cell(z)
        loop j=load(i) c=lt(j,n) brf(c) ia=mul(j,s) ib=add(ia,one) mset$w(a,ib,j) inc=add(j,one) store(i,inc) end
        store(i,z) acc=cell(z)
        loop k=load(i) b=lt(k,n) brf(b) ic=mul(k,s) id=add(ic,one) v=mget$w(a,id) av=load(acc) nv=add(av,v) store(acc,nv) next=add(k,one) store(i,next) end load(acc)"
        Test-Loop "stride$w$stride" $src 465 '4c89da48ffca48f7e2'
    }
}
$src='r4 named :u n=lit[19] one=lit[1] z=lit[0] k=lit[4294967297] sz=lit[152] bits=lit[32]
a=mnew(sz) msetlen(a,sz) d=mnew(sz) msetlen(d,sz) i=cell(z)
loop j=load(i) c=lt(j,n) brf(c) v=add(k,j) msetq(a,j,v) inc=add(j,one) store(i,inc) end store(i,z)
loop t=load(i) b=lt(t,n) brf(b) x=mgetq(a,t) y=mul(x,k) msetq(d,t,y) inc2=add(t,one) store(i,inc2) end
q=mgetq(d,one) shr(q,bits)'
Test-Loop 'mul64' $src 3 'c4c10d73f620'
foreach($w in 'd','q'){
    $map="r4 named :u n=lit[29] s=lit[3] z=lit[0] one=lit[1] sz=lit[704] a=mnew(sz) msetlen(a,sz) b=mnew(sz) msetlen(b,sz)
    i=cell(z) loop j=load(i) c=lt(j,n) brf(c) ia=mul(j,s) ib=add(ia,one) mset$w(a,ib,j) inc=add(j,one) store(i,inc) end
    store(i,z) loop k=load(i) ok=lt(k,n) brf(ok) ic=mul(k,s) id=add(ic,one) x=mget$w(a,id) y=mul(x,s) mset$w(b,id,y) next=add(k,one) store(i,next) end
    store(i,z) acc=cell(z) loop l=load(i) yes=lt(l,n) brf(yes) ie=mul(l,s) ig=add(ie,one) v=mget$w(b,ig) old=load(acc) total=add(old,v) store(acc,total) last=add(l,one) store(i,last) end load(acc)"
    Test-Loop "scatter$w" $map 1218 '4d01c8(48)?8b442418'
}
function Format-Slot([int]$n){if($n -lt 10){return "$n"};return "($n)"}
$body='r4 u:u lit[1] add01'
for($j=2;$j -le 400;$j++){$body+=' add'+(Format-Slot $j)+'1'}
$body+=' u:u lit[88888888] add01'
Set-Content "$d/leaf.rn" $body -Encoding ascii
Test-Loop 'large' "r4 use[$d/leaf.rn] :u lit[7] mcall000" 407
$bytes0=(Get-Item "$d/large0.exe").Length
$bytes1=(Get-Item "$d/large1.exe").Length
$flat=$body -replace '^r4 u:u ','r4 :u lit[7] ' -replace ' u:u lit\[88888888\].*',''
Set-Content "$d/flat.rn" $flat -Encoding ascii
& $Compiler build "$d/flat.rn" --opt -o "$d/flat.exe" | Out-Null
if($LASTEXITCODE -or (Get-FileHash "$d/flat.exe").Hash -ne (Get-FileHash "$d/large1.exe").Hash){
    throw 'large cross-module inline + dead function elimination differ from manual expansion'
}
Write-Host "PASS LTO byte identity, size $bytes0 -> $bytes1"
}finally{Pop-Location}
