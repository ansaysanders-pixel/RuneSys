# No Cargo, third-party runtime, or network required.
param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc=(Resolve-Path -LiteralPath $Compiler).Path
    $dir='bootstrap/out/phase2_test_'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory $dir | Out-Null
    $counts=@{native=0;reject=0;lower=0}
    function Test-Native([string]$name,[int]$want,[string]$src='') {
        $path="examples/$name.rn"
        if ($src) {
            $path="$dir/$name.rn"
            Set-Content -LiteralPath $path -Value $src -Encoding ascii
        }
        $result=& $rc check $path --allow-cap=ffi
        if($LASTEXITCODE){throw "$name check $result"}
        foreach($mode in 'base','opt') {
            $bin="$dir/$name-$mode.exe"
            $options=@()
            if($mode -eq 'opt'){$options+='--opt'}
            $result=& $rc build $path --allow-cap=ffi -o $bin @options
            if($LASTEXITCODE -or !(Test-Path $bin)){throw "$name $mode build $result"}
            $proc=Start-Process -FilePath $bin -WindowStyle Hidden -PassThru
            try {
                if(!$proc.WaitForExit(4000)){$proc.Kill();throw "$name $mode timeout"}
                if($proc.ExitCode -ne $want){throw "$name $mode expected $want got $($proc.ExitCode)"}
            } finally { $proc.Dispose() }
            $counts.native++
        }
    }
    function Test-Reject([string]$code,[string]$src,[int]$line=0){
        $p="$dir/error$($counts.reject).rn"
        Set-Content -LiteralPath $p -Value $src -Encoding ascii
        if ($line) { $answer=& $rc rust $p } else { $answer=& $rc check $p --allow-cap=ffi }
        if(!$LASTEXITCODE){throw "accepted $code $src"}
        $reason=($answer | ConvertFrom-Json).err
        if($reason.code -ne $code -or ($line -and $reason.line -ne $line)){throw "expected $code line $line got $answer"}
        $counts.reject++
    }
    Test-Native iter_chain 15
    Test-Native poll_async 42
    Test-Native std_traits 42
    Test-Native takewhile 6 'r4 named closure[low(k;x):b] lt(x,k) endclosure :u k=lit[4] n=lit[10] iter[range:n|take_while(low,k)|sum]'
    Test-Native tap 2 'r4 named cap[ffi] closure[track(m:m;x):u] z=lit[0] mset(m,z,x) lit[12] endclosure :u n=lit[10] a=lit[2] z=lit[0] m=mnew(n) msetlen(m,n) q=iter[range:n|inspect(track,m)|take(a)|sum] x=mget(m,z) mfree(m) add(q,x)'
    Test-Native short 6 'r4 named closure[low(k;x):b] lt(x,k) endclosure :u k=lit[4] n=lit[10] iter[range:n|filter(low,k)|take_while(low,k)|sum]'
    Test-Native stop_on_false 1 'r4 named closure[neq2(x):b] t=lit[2] hit=eq(x,t) not(hit) endclosure :u n=lit[10] iter[range:n|take_while(neq2)|sum]'
    Test-Reject E_ITER_STAGE 'r4 named :u n=lit[5] iter[range:n|take()|sum]'
    Test-Reject E_ITER_STAGE 'r4 named :u n=lit[5] iter[range:n|filter()|sum]'
    Test-Reject E_ITER_STAGE 'r4 named :u n=lit[5] iter[range:n|inspect()|sum]'
    Test-Native early_drop 42
    $contract=(& $rc prove examples/early_drop.rn --allow-cap=ffi) | ConvertFrom-Json
    if($LASTEXITCODE -or $contract.status -ne 'PROVED' -or $contract.drop_sites -ne 2 -or $contract.branch_joins -ne 1){
        throw 'expected a destructor on each possible exit'
    }
    $base=(Get-Content examples/early_drop.rn -Raw) -replace '\s+',' '
    Test-Native early_taken 8 ($base.Replace('eq(z,n)','eq(z,z)'))
    Test-Native early_else 8 ($base.Replace('if(same) ret(n) end','if(same) mset(p,z,value) else ret(n) end'))
    Test-Native early_nested 42 ($base.Replace('if(same) ret(n) end','if(same) q=own(n,0) if(same) ret(n) end end'))
    Test-Native early_high 42 ($base.Replace('p=own',(('lit[1] '*145)+'p=own')))
    $manual='r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] p=mnew(n) msetlen(p,n) same=eq(z,n) '
    Test-Native manual 42 ($manual+'if(same) mfree(p) ret(n) end mset(p,z,v) y=mget(p,z) mfree(p) add(z,y)')
    Test-Reject E_REGION_FREED ($manual+'if(same) mfree(p) ret(n) else mfree(p) end mget(p,z)')
    Test-Reject E_REGION_FREED ($manual+'if(same) mfree(p) else mfree(p) ret(n) end mget(p,z)')
    Test-Reject E_REGION_SCOPE ($manual.Replace('p=mnew',(('lit[1] '*145)+'p=mnew'))+'if(same) mfree(p) end mget(p,z)')
    Test-Reject E_REGION_SCOPE ($manual+('if(same) '*20)+'mfree(p) '+('end '*20)+'mget(p,z)')
    Test-Reject E_REGION_SCOPE ($manual+'loop brf(same) mfree(p) end lit[42]')
    Test-Reject E_DROP_SCOPE ($base.Replace('ret(n)','drop(p)'))
    Test-Native range 45 'r4 named :u n=lit[10] iter[range:n|sum]'
    Test-Native capture 42 'r4 named closure[plus(k;x):u] add(k,x) endclosure :u a=lit[40] b=lit[2] ccall(plus,a,b)'
    Test-Native map 65 'r4 named closure[plus(k;x):u] add(k,x) endclosure :u n=lit[10] k=lit[2] iter[range:n|map(plus,k)|sum]'
    Test-Native chain 15 'r4 named closure[plus(k;x):u] add(k,x) endclosure closure[below(limit;x):b] lt(x,limit) endclosure :u n=lit[10] k=lit[2] lim=lit[8] num=lit[3] iter[range:n|map(plus,k)|filter(below,lim)|skip(k)|take(num)|sum]'
    Test-Native ga 42 'r4 named gat[0:0:T:T] gat_apply(0,0,u):u lit[1] add01 :u v=lit[41] call(0,v)'
    Test-Native async 42 'r4 named cap[ffi] asyncfn[fetch] x=lit[42] await_yield await_ready(x) endasync :u size=async_frame_size(fetch) p=async_fn(fetch) m=mnew(size) msetlen(m,size) ptr=mptr(m) z=lit[0] pwq(ptr,z) r=call(0,ptr,z,z) s=call(0,ptr,z,z) mfree(m) two=lit[2] shr(s,two)'
    Test-Native twice 11 'r4 named :u n=lit[10] a=lit[2] b=lit[3] iter[range:n|skip(a)|skip(b)|take(b)|take(a)|sum]'
    Test-Native twotake 5 'r4 named :u n=lit[10] a=lit[2] b=lit[5] iter[range:n|take(b)|skip(a)|take(a)|sum]'
    Test-Native bounded 2 'r4 named cap[ffi] closure[track(m:m;x):u] z=lit[0] mset(m,z,x) add(x,z) endclosure :u n=lit[10] a=lit[2] z=lit[0] m=mnew(n) msetlen(m,n) q=iter[range:n|map(track,m)|take(a)|sum] x=mget(m,z) mfree(m) add(q,x)'
    Test-Native any 1 'r4 named closure[lt3(v):b] t=lit[3] lt(v,t) endclosure :u n=lit[10] iter[range:n|any(lt3)]'
    Test-Native all 0 'r4 named closure[lt3(v):b] t=lit[3] lt(v,t) endclosure :u n=lit[10] iter[range:n|all(lt3)]'
    Test-Native fold 47 'r4 named closure[plus(a,b):u] add(a,b) endclosure :u n=lit[10] a=lit[2] iter[range:n|fold(a,plus)]'
    Test-Native take_none 0 'r4 named cap[ffi] closure[track(m:m;x):u] z=lit[0] a=lit[7] mset(m,z,a) add(x,z) endclosure :u n=lit[12] z=lit[0] m=mnew(n) msetlen(m,n) mset(m,z,z) q=iter[range:n|map(track,m)|take(z)|count] x=mget(m,z) mfree(m) add(q,x)'
    Test-Native take_filter 0 'r4 named closure[small(v):b] limit=lit[2] lt(v,limit) endclosure :u n=lit[10] a=lit[2] iter[range:n|take(a)|filter(small)|skip(a)|count]'
    Test-Reject E_ITER_STAGE 'r4 named :u n=lit[5] iter[range:n|bad|sum]'
    Test-Reject E_ITER_STAGE ('r4 named :u n=lit[2] iter[range:n'+ ('|skip(n)'*35)+'|sum]')
    Test-Reject E_CLOSURE_UNKNOWN 'r4 named :u x=lit[1] ccall(missing,x)'
    Test-Reject E_CLOSURE_ARITY 'r4 named closure[f(x):u] add00 endclosure :u x=lit[1] ccall(f,x,x)'
    Test-Reject E_ASYNC_SYNTAX 'r4 named cap[ffi] asyncfn[f] await_yield endasync :u lit[0]'
    Test-Reject E_TRAIT_GAT 'r4 named gat_apply(0,0,u):u lit[0] :u lit[0]'
    Test-Reject E_STD_TRAIT 'r4 named traits[std] :u x=lit[1] into(0,x)'
    Test-Reject E_RUST_FORM "r4 rust`nfn main()`ninvalid form`nend" 3
    Test-Reject E_RUST_FORM 'r4 :u lit[0]' 1
    Test-Reject E_RUST_FORM "r4 rust`nend" 2
    foreach ($source in 'interop/rust-native/src/main.rn','interop/rust-native/core/src/lib.rn','interop/rust-native/macros/src/lib.rn'){
        $out=& $rc rust $source
        if($LASTEXITCODE -or $out.Count -ne (Get-Content $source).Count){throw "source map error $source"}
        $counts.lower++
    }
    "PASS phase2 native=$($counts.native) reject=$($counts.reject) rust_source_maps=$($counts.lower)"
} finally {Pop-Location}
