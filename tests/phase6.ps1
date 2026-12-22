param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc=(Resolve-Path $Compiler).Path
    $dir='bootstrap/out/phase6_'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $stats=@{run=0;reject=0;check=0}
    function Assert-Result($ok,$message) {
        if (!$ok) {throw $message}
        $stats.check++
    }
    function Write-Fixture($name,$text) {
        $src="$dir/$name.rn"
        [IO.File]::WriteAllText("$pwd/$src",$text,[Text.Encoding]::ASCII)
        $src
    }
    function Expect-Reject($code,$src,$verb='check') {
        $argsList=@($verb,$src,'--allow-cap=ffi')
        if ($verb -eq 'build') { $argsList+=@('-o',"$dir/rejected.exe") }
        $result= & $rc @argsList
        if (!$LASTEXITCODE -or ($result -join ' ') -notmatch $code) {
            throw "$src $verb expected $code got $result"
        }
        $stats.reject++
    }
    function Run-Native($src,[int]$want=42) {
        foreach ($mode in 'base','opt') {
            $exe="$dir/$([IO.Path]::GetFileNameWithoutExtension($src))-$mode.exe"
            $flags=@('--allow-cap=ffi')
            if ($mode -eq 'opt') { $flags+='--opt' }
            $result=& $rc build $src -o $exe @flags
            if ($LASTEXITCODE) { throw "$mode $src build failed $result" }
            $proc=Start-Process -FilePath $exe -WindowStyle Hidden -PassThru
            try {
                if (!$proc.WaitForExit(10000)) { $proc.Kill();throw "timeout $src" }
                if ($proc.ExitCode -ne $want) {throw "$src $mode expected $want got $($proc.ExitCode)"}
            } finally {$proc.Dispose()}
            $stats.run++
        }
    }

    foreach ($name in 'async','defer','traits','origins','bits') { Run-Native "examples/p6_$name.rn" }
    $mir=& $rc mir examples/p6_bits.rn | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $mir.domain -eq 'scalar') 'scalar MIR'
    Assert-Result (($mir.nodes[2].uses -join ',') -eq '0,1') 'direct operands'
    Assert-Result (($mir.nodes[0].live_out -join ',') -eq '0') 'live_out'
    Assert-Result ($mir.nodes[2].implicit_return -eq 2 -and $mir.nodes[2].live_out[0] -eq 2) 'return consumes the last slot'
    $implicit=Write-Fixture implicit 'r4 named :u z=lit[0] o=lit[1] no=lt(o,z) if(no) bad=lit[42] end'
    Expect-Reject E_MIR_UNINIT $implicit
    $badregion=Write-Fixture regionhole 'r4 named region[nll] :u z=lit[0] o=lit[1] no=lt(o,z) if(no) bad=lit[42] end'
    Expect-Reject E_MIR_UNINIT $badregion
    $dead=Write-Fixture dead 'r4 named :u x=lit[42] ret(x) lit[0]'
    $graph=& $rc mir $dead | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $graph.nodes[1].reachable -and !$graph.nodes[2].reachable) 'return cuts reachability'
    $bad=Write-Fixture hole 'r4 named :u z=lit[0] b=eq(z,z) if(b) x=lit[42] end add(x,z)'
    foreach($verb in 'mir','check','build') { Expect-Reject E_MIR_UNINIT $bad $verb }
    $badloop=Write-Fixture loophole 'r4 named :u z=lit[0] b=eq(z,z) loop brf(b) x=lit[42] end add(x,z)'
    Expect-Reject E_MIR_UNINIT $badloop
    $graph=& $rc mir examples/p6_origins.rn --allow-cap=ffi | ConvertFrom-Json
    $call=$graph.nodes | Where-Object token -like 'call*'
    Assert-Result ($LASTEXITCODE -eq 0 -and $call.origins.Count -eq 16 -and $call.origins[-1] -eq 48) 'all 16 possible origins'
    $src=Get-Content examples/p6_origins.rn -Raw
    foreach ($slot in '3','(24)','(48)') {
        $err=Write-Fixture premature ($src.Replace('mget(51)1',"mfree$slot mget(51)1"))
        Expect-Reject E_REGION_BORROW $err
    }
    $life=Write-Fixture bound ($src.Replace('p:_]','p:a]'))
    Expect-Reject E_REGION_LIFETIME $life
    $pr=& $rc prove examples/p6_origins.rn --allow-cap=ffi | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $pr.lifetime_contracts -eq 1 -and $pr.returned_loans -gt 0) 'inferred lifetime'
    $tr=Get-Content examples/p6_traits.rn -Raw
    Expect-Reject E_TRAIT_BOUND (Write-Fixture bound1 ($tr.Replace('?Source=u+Filter=b','?Source=u+Filter=u')))
    Expect-Reject E_TRAIT_BOUND (Write-Fixture bound2 ($tr.Replace('Pipeline+Source=u','Pipeline+Source=b')))
    Expect-Reject E_TRAIT_NEGATIVE (Write-Fixture negative ($tr.Replace('forbid[0:Filter=u]','forbid[0:Filter=b]')))
    Expect-Reject E_TRAIT_SYNTAX (Write-Fixture dup ($tr.Replace('?Source=u+Filter=b','?Source=u+Source=b')))
    Run-Native (Write-Fixture reordered ($tr.Replace('?Source=u+Filter=b','?Filter=b+Source=u')))
    $df=Get-Content examples/p6_defer.rn -Raw
    $pr=& $rc prove examples/p6_defer.rn --allow-cap=ffi|ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $pr.drop_sites -eq 2) 'deferred call plus owner free'
    $order=$df.Replace('m:u z=lit[0] x=lit[42] mset(0,z,x)',"m:u z=lit[0] x=lit[42] mset(0,z,x)`nm:u z=lit[0] x=lit[7] mset(0,z,x)").Replace('defer(0,a)','defer(0,a) defer(1,a)')
    Run-Native (Write-Fixture reverse $order)
    Expect-Reject E_DEFER_SYNTAX (Write-Fixture invalid ($df.Replace('defer(0,a)','defer(0,a,z)')))
    $async=Get-Content examples/p6_async.rn -Raw
    $prefix='r4 named cap[ffi] '
    Run-Native (Write-Fixture high ($prefix+'asyncfn[f] x=lit[9223372036854775808] await_yield await_ready(x) endasync :u v=block_on(f) bits=lit[58] shr(v,bits)')) 32
    Run-Native (Write-Fixture twice ($prefix+'asyncfn[f] x=lit[21] await_yield await_ready(x) endasync :u a=block_on(f) b=block_on(f) add(a,b)'))
    Expect-Reject E_ASYNC_DUP (Write-Fixture duptask ($async.Replace(':u block_on(fetch)','asyncfn[fetch] y=lit[0] await_ready(y) endasync :u lit[0]')))
    Expect-Reject E_ASYNC_SYNTAX (Write-Fixture unresolved ($async.Replace('block_on(fetch)','block_on(none)')))
    Expect-Reject E_ASYNC_SYNTAX (Write-Fixture late ($async.Replace('await_ready(z)','await_ready(z) await_yield')))
    foreach ($op in 'and','or','xor','shl','shr') {
        foreach ($count in 0,1,2,63,64,65) {
            $expected=switch($op) {
                and {21 -band $count}
                or {21 -bor $count}
                xor {21 -bxor $count}
                shl {if($count -lt 64){[uint64]21 -shl $count}else{0}}
                shr {if($count -lt 64){[uint64]21 -shr $count}else{0}}
            }
            $path=Write-Fixture "bits_$op$count" "r4 named :u a=lit[21] b=lit[$count] $op(a,b)"
            $log=& $rc prove --e2e --require-result $path
            Assert-Result ($LASTEXITCODE -eq 0 -and $log -match ('"return_u64":'+$expected+',') -and $log -match '"integer_result_checked":true') "$op $count expected $expected got $log"
        }
    }
    $code=[IO.File]::ReadAllBytes("$pwd/$dir/p6_bits-opt.exe")
    $hex=[BitConverter]::ToString($code,512,160)
    Assert-Result ($hex -match '48-B8-2A-00-00-00-00-00-00-00') 'or constant fold missing'
    $proof=& $rc prove --equiv-bits examples/p6_equiv.rn | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $proof.status -eq 'PROVED' -and $proof.patterns -eq 4 -and $proof.scope -eq 'source-only') 'XOR identity'
    Assert-Result ($proof.source_sha256 -eq (Get-FileHash examples/p6_equiv.rn).Hash) 'proof binds original input'
    $eight=Write-Fixture eight 'r4 uuuuuuuu:u and07 or18 uuuuuuuu:u or10 or17 and89'
    $proof=& $rc prove --equiv-bits $eight | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -eq 0 -and $proof.patterns -eq 256) '8 arguments, distributive law'
    $neq=Write-Fixture nonequal 'r4 uu:u or01 uu:u xor01'
    $counter=& $rc prove --equiv-bits $neq | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -ne 0 -and $counter.err.code -eq 'E_EQUIV_COUNTEREXAMPLE' -and $counter.all_ones_arg_mask -eq 3 -and $counter.right -eq 0) 'concrete counterexample'
    $mask=Write-Fixture mask 'r4 u:u lit[32] and01 u:u lit[64] and01'
    $counter=& $rc prove --equiv-bits $mask | ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -ne 0 -and $counter.left -eq 32 -and $counter.right -eq 64) 'different constant bit positions'
    foreach ($invalid in 'r4 u:u add00 u:u or00','r4 u:u or00 uu:u or00','r4 u:u or00','r4 u:u or00 u:u or00 u:u or00') {
        $path=Write-Fixture unsupported $invalid
        $res=& $rc prove --equiv-bits $path
        Assert-Result ($LASTEXITCODE -ne 0 -and $res -match 'E_EQUIV_UNSUPPORTED') "unsupported equivalence $invalid"
    }
    "PASS phase6 run=$($stats.run) reject=$($stats.reject) check=$($stats.check)"
} finally { Pop-Location }
