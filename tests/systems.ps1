param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir='bootstrap/out/x64-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $stats=@{negative=0;native=0;proof=0}
    function Test-Runner($src,$want,[string[]]$flags=@()) {
        $exe="$dir/a$($stats.native).exe"
        $report=& $Compiler build $src -o $exe @flags | ConvertFrom-Json
        if($LASTEXITCODE -or !$report.built){throw "$src $($report.err.code)"}
        $process=Start-Process -FilePath ".\$exe" -PassThru -WindowStyle Hidden
        if(!$process.WaitForExit(7000)){$process.Kill();throw "$src timeout"}
        if($process.ExitCode -ne $want){throw "$src returned $($process.ExitCode), expected $want"}
        $stats.native++
    }
    function Test-Refusal($text,$code,$command='check'){
        $path="$dir/reject.rn"
        Set-Content -LiteralPath $path -Value $text -Encoding ascii
        $r=& $Compiler $command $path --allow-cap=ffi | ConvertFrom-Json
        if(!$LASTEXITCODE -or $r.ok -or $r.err.code -ne $code){throw "$command expected $code, got $($r.err.code) for $text"}
        $stats.negative++
    }
    function Test-Certificate($path,$method) {
        $r=& $Compiler prove $path --allow-cap=ffi | ConvertFrom-Json
        if($LASTEXITCODE -or $r.status -ne 'PROVED' -or $r.method -ne $method -or $r.source_sha256 -ne (Get-FileHash $path).Hash){throw "$path proof"}
        $stats.proof++
        return $r
    }
    $s=Get-Content examples/kernel.rn -Raw
    $r=Test-Certificate examples/kernel.rn 'x64-static-layout'
    if($r.entry -ne 1 -or $r.stack_required -ne 2088 -or $r.functions -ne 3){throw 'call graph'}
    foreach($format in 'raw','disk','elf','linux'){
        $path="$dir/$format.rn"
        $bin="$dir/$format.bin"
        $s.Replace('entry[1] disk',"entry[1] $format") | Set-Content -Encoding ascii $path
        $hash=(Get-FileHash $path).Hash
        $o=& $Compiler build $path -o $bin | ConvertFrom-Json
        if($LASTEXITCODE -or !$o.built -or (Get-FileHash $path).Hash -ne $hash){throw $format}
        $b=[IO.File]::ReadAllBytes((Resolve-Path $bin))
        if($format -eq 'raw'){
            if($b.Length -ne $o.code_bytes -or $b[0] -ne 250){throw 'raw'}
            $raw=[Convert]::ToBase64String($b)
        } elseif($format -eq 'disk'){
            if($b.Length -ne 524288 -or [BitConverter]::ToUInt16($b,510) -ne 43605 -or
               [BitConverter]::ToUInt32($b,235) -ne 65536 -or [BitConverter]::ToUInt16($b,390) -ne 4096 -or
               [BitConverter]::ToUInt16($b,386) -ne [math]::Ceiling($o.code_bytes/512) -or
               [Convert]::ToBase64String($b,512,$o.code_bytes) -cne $raw){throw 'boot payload'}
        } else {
            if([BitConverter]::ToUInt32($b,0) -ne 1179403647 -or $b[4] -ne 2 -or
               [BitConverter]::ToUInt16($b,18) -ne 62 -or [BitConverter]::ToUInt64($b,24) -ne 65536 -or
               $b[68] -ne 5 -or $b[124] -ne 6 -or [BitConverter]::ToUInt64($b,136) -ne 196608){throw 'ELF headers'}
            if($format -eq 'elf' -and [Convert]::ToBase64String($b,4096,$o.code_bytes) -cne $raw){throw 'bare ELF payload'}
        }
    }
    $header='r4 named bare[x86_64] layout[4198400,4718592,64,5242880,0] entry[0] win64'
    $win=$header.Replace('entry[0]','entry[1]')+" "+$s.Substring($s.IndexOf('u:u '),$s.IndexOf('r=lit[82]')-$s.IndexOf('u:u '))+' peek(p) :u lit[99]'
    $win | Set-Content "$dir/host.rn" -Encoding ascii
    Test-Runner "$dir/host.rn" 63
    Test-Runner examples/x64_mix.rn 1313192498
    Test-Runner examples/x64_vec.rn 30
    Test-Runner examples/x64_array.rn 91
    Test-Runner examples/x64_lanes.rn 1546770691
    Test-Runner examples/x64_update.rn 1313192498
    Test-Runner examples/x64_simd.rn 1546770691
    $a=Test-Certificate examples/x64_array.rn 'x64-static-layout'
    if($a.word_index_guards -ne 4){throw 'index guards'}
    $cases=@(
        @('a=lit[123] b=lit[7] x=cell(a) subto(x,b) andto(x,b) orto(x,b) xorto(x,b) load(x)',0),
        @('a=lit[5] v=pair(a,a) c=vcell(v) vsubto(c,v) vorto(c,v) vandto(c,v) s=vget(c) vlo(s)',5),
        @('a=lit[6] b=lit[10] x=cell(a) y=cell(b) multo(x,y) subto(x,y) load(x)',50),
        @('a=lit[4294967295] b=lit[32] v=shl(a,b) shr(v,b)',-1),
        @('a=lit[5] b=lit[0] rem(a,b)',5),
        @('a=lit[5] b=lit[0] div(a,b)',-1),
        @('a=lit[17] b=lit[20] c=cell(a) t=lt(b,a) if(t) store(c,a) else store(c,b) end load(c)',20),
        @('p=ram[56] a=lit[18446744073709551615] b=lit[17] putq(p,a,b) getq(p,a,b)',17),
        @('a=lit[10] b=lit[20] x=pair(a,b) y=pair(b,a) v=vor(x,y) w=vand(v,x) vhi(w)',20),
        @('a=lit[2] b=lit[3] c=lit[5] d=lit[7] e=lit[9] f=lit[11] g=lit[13] h=lit[15] i=lit[17] j=lit[19] k=lit[21] l=lit[23] m=lit[25] n=lit[27] o=lit[29] p=lit[31] q=cell(p) store(q,o) load(q)',29)
    )
    foreach($case in $cases){
        "$header :u $($case[0])" | Set-Content "$dir/case.rn" -Encoding ascii
        Test-Runner "$dir/case.rn" $case[1]
    }
    $header.Replace('entry[0]','entry[1]')+' uuuuuuuu:u add(0,7) :u a=lit[11] b=lit[13] call(0,a,a,a,a,b,b,b,b)' |Set-Content "$dir/args.rn" -Encoding ascii
    Test-Runner "$dir/args.rn" 24
    foreach($bad in @($s.Replace('entry[1]','entry[3]'),$s.Replace('196608','65536'),$s.Replace('524288','196752'),$s.Replace('ram[8]','ram[128]'),$s.Replace('ram[8]','ram[7]'),$s.Replace('65536','65552'),"$header :u p=ram[56] v=vload(p) vhi(v)")){
        Test-Refusal $bad 'E_BARE_LAYOUT' prove
    }
    Test-Refusal $s.Replace('entry[1]','entry[0]') 'E_BARE_TYPE'
    Test-Refusal "$header :u a=lit[1] peek(a)" 'E_BARE_TYPE'
    Test-Refusal "$header :u a=lit[1] addto(a,a) lit[0]" 'E_BARE_TYPE'
    Test-Refusal "$header :u a=lit[1] x=cell(a) guardlt(x,a) lit[0]" 'E_BARE_SYNTAX'
    Test-Refusal "$header :u a=lit[1] v=pair(a,a) add(v,a)" 'E_BARE_TYPE'
    Test-Refusal "$header :u lit[18446744073709551616]" 'E_BARE_SYNTAX'
    Test-Refusal "$header :u a=lit[1] send(a) lit[0]" 'E_BARE_SYNTAX'
    Test-Refusal 'r4 named poly[ub,uu] TU:U ret(1) endpoly :u lit[0]' 'E_NAMED_SYNTAX'
    $r=Test-Certificate examples/region.rn 'r4-region-loans'
    if($r.obligations -ne 16){throw 'region obligations'}
    $m=Get-Content examples/region.rn -Raw
    Test-Refusal $m.Replace('size=lit[8]','size=lit[1]').Replace('offset=lit[0]','offset=lit[1]') E_REGION_BOUNDS prove
    Test-Refusal $m.Replace('call(1,first)','call(0,first,value)') E_REGION_BORROW prove
    Test-Refusal $m.Replace('unb(second)','') E_REGION_BORROW
    Test-Refusal $m.Replace('unb(mut)','') E_REGION_BORROW
    Test-Refusal $m.Replace('mfree(owner)','mfree(buffer)') E_REGION_MOVED
    Test-Refusal $m.Replace(' mfree(owner)','') E_REGION_LEAK
    Test-Refusal $m.Replace('sub(a,b)','eq(a,b)') E_RET_TYPE prove
    Test-Refusal 'r4 named region[checked] mm:u z=lit[0] mset(0,z,z) mget(1,z) :u n=lit[8] a=mnew(n) msetlen(a,n) v=call(0,a,a) mfree(a) add(n,v)' E_REGION_ALIAS prove
    Test-Refusal 'r4 named region[checked] :u z=lit[0] t=eq(z,z) n=lit[8] loop a=mnew(n) brf(t) mfree(a) end lit[0]' E_REGION_SCOPE prove
    Test-Refusal 'r4 named region[checked] :u z=lit[0] n=lit[8] a=mnew(n) t=eq(z,z) if(t) mfree(a) end lit[0]' E_REGION_SCOPE
    $mod=& $Compiler fmt tools/executor.named.rn --allow-cap=ffi
    if($LASTEXITCODE -or $mod -cne (Get-Content std/executor.rn -Raw).Trim()){throw 'executor source'}
    foreach($mode in 'default','opt'){
        $opts=@('--allow-cap=ffi')
        if($mode -eq 'opt'){$opts+='--opt'}
        Test-Runner examples/poly_multi.rn 0 $opts
        Test-Runner examples/region.rn 0 $opts
        Test-Runner tests/executor.rn 0 $opts
    }
    Write-Host "PASS $($stats.native) native runs, $($stats.negative) rejections, $($stats.proof) proofs, 4 image checks"
} finally {Pop-Location}
