param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc=(Resolve-Path $Compiler).Path
    $dir='bootstrap/out/phase7_'+[guid]::NewGuid().ToString('N')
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


    foreach ($name in 'project','guard','race','join') { Run-Native "examples/p7_$name.rn" }
    foreach ($name in 'gui_net','collie','p6_async','p6_origins','p7_project','p7_join','p7_guard','r4_p4_adt_std') {
        $g=& $rc mir "examples/$name.rn" --allow-cap=ffi,io | ConvertFrom-Json
        Assert-Result (!$LASTEXITCODE -and $g.nodes.Count -gt 1) "missing graph $name"
        $missing=@($g.nodes | Where-Object {$null -ne $_.def -and $_.type -notmatch '^[ubxmc]$'})
        Assert-Result (!$missing.Count) "$name missing type $($missing.token)"
        $incorrect=@($g.nodes|Where-Object {$_.uses.Count -ne $_.use_types.Count -or $_.use_types -contains '_'})
        Assert-Result (!$incorrect.Count) "$name incomplete operand types $($incorrect.token)"
        if ($name -eq 'p7_project') {
            $call=$g.nodes|Where-Object token -like 'tcall*'
            Assert-Result (($call.uses -join ',') -eq '0') 'trait selectors are immediates'
        }
        if ($name -eq 'r4_p4_adt_std') {
            $arms=@($g.nodes|Where-Object token -like 'arm*')
            Assert-Result ($arms.Count -eq 3 -and $arms[0].succ[1] -eq $arms[1].id -and $arms[1].succ[1] -eq $arms[2].id) 'match failure edges'
            $armEnd=$g.nodes|Where-Object {$_.fn -eq 1 -and $_.id -eq ($arms[1].id-1)}
            Assert-Result ($armEnd.succ[0] -gt $arms[2].id) 'no arm fallthrough'
        }
    }
    $bare=& $rc mir examples/x64_update.rn | ConvertFrom-Json
    $guardNode=$bare.nodes | Where-Object token -like 'guardlt*'
    Assert-Result (!$LASTEXITCODE -and $bare.domain -eq 'bare' -and $guardNode.type -eq 'e' -and ($guardNode.succ -join ',') -eq '9,16') 'guardlt body and loop exit'
    Assert-Result (($guardNode.use_types -join ',') -eq 'u,c' -and $bare.nodes[15].succ[0] -eq $guardNode.id) 'guardlt loop back edge'
    $lanes=& $rc mir examples/x64_lanes.rn | ConvertFrom-Json
    $write=$lanes.nodes | Where-Object token -like 'vset*'
    Assert-Result (!$LASTEXITCODE -and ($write.use_types -join ',') -eq 'w,v' -and $write.type -eq 'e') 'vector cell write'
    $kernel=& $rc mir examples/kernel_os.rn | ConvertFrom-Json
    $cr=$kernel.nodes | Where-Object token -eq 'rcr3'
    Assert-Result (!$LASTEXITCODE -and $cr.type -eq 'u' -and $cr.uses.Count -eq 0) 'control register number is not a slot'
    $ram=@($kernel.nodes | Where-Object token -like 'poke*')
    Assert-Result (($ram[0].use_types -join ',') -eq 'p,u' -and ($ram[1].use_types -join ',') -eq 'u,p' -and $ram[0].type -eq 'e') 'RAM address type in slot order'
    $barePrefix='r4 bare[x86_64] layout[4198400,4718592,64,5242880,0] entry[0] win64 :u '
    Expect-Reject E_SYNTAX (Write-Fixture overflowSlot ($barePrefix+'lit[42] add0(18446744073709551626)'))
    Expect-Reject E_BARE_SYNTAX (Write-Fixture extraArg ($barePrefix+'lit[0] loop0 lt00 brf1 end lit[42]'))
    $badLib=Write-Fixture badLib 'r4 u:u lit[0] cell1 lt10 if3 lit[5] add04 store25 else lit[3] add06 store27 end load2'
    $bad=Write-Fixture module "r4 use[$badLib] :u lit[7] mcall000"
    foreach ($verb in 'check','mir','build') { Expect-Reject E_MIR_UNINIT $bad $verb }
    $badFfi=Write-Fixture ffi 'r4 named cap[ffi] ext[KERNEL32.dll:GetCurrentProcessId] :u z=lit[0] no=lt(z,z) if(no) pid=xcall(0) end add(pid,z)'
    Expect-Reject E_MIR_UNINIT $badFfi
    $noOut="$dir/uninitialized.exe"
    $res=& $rc build $badFfi --opt --allow-cap=ffi -o $noOut
    Assert-Result ($LASTEXITCODE -and $res -match 'E_MIR_UNINIT' -and !(Test-Path $noOut)) 'pre-opt uninit'
    $free='r4 named cap[ffi] :u n=lit[8] z=lit[0] a=mnew(n) msetlen(a,n) '
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture ptr ($free+'p=mptr(a) mfree(a) prq(p)'))
    foreach ($expr in 'add(p,z)','add(z,p)','sub(p,z)','sel(ok,p,z)','sel(ok,z,p)') {
        $s=Write-Fixture derived ($free+"p=mptr(a) ok=lt(z,n) q=$expr mfree(a) prq(q)")
        Expect-Reject E_MIR_INVALIDATED $s
    }
    $pointers=$free+'b=mnew(n) msetlen(b,n) p=mptr(a) v=mptr(b) ok=lt(z,n) t=sel(ok,v,p) q=add(z,t) '
    foreach ($owner in 'a','b') {
        $s=Write-Fixture "mixed$owner" ($pointers+"mfree($owner) prq(q)")
        Expect-Reject E_MIR_INVALIDATED $s mir
        $msg=& $rc build $s --opt --allow-cap=ffi -o $noOut
        Assert-Result ($LASTEXITCODE -and $msg -match 'E_MIR_INVALIDATED' -and !(Test-Path $noOut)) "pre-opt derived pointer $owner"
    }
    $highOrigin=$free.Replace('a=mnew(n)',(('lit[1] '*70)+'a=mnew(n)'))
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture origin70 ($highOrigin+'p=mptr(a) q=add(p,z) mfree(a) prq(q)'))
    Run-Native (Write-Fixture unrelated ($pointers+'other=mnew(n) mfree(other) answer=lit[42] pwq(q,answer) got=prq(q) mfree(b) mfree(a) add(z,got)'))
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture slice ($free+'s=mslice(a,z,n) p=sptr(s) mfree(a) prq(p)'))
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture moving ($free+'b=move(a) mlen(a)'))
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture loopfree ($free+'ok=lt(z,n) loop brf(ok) mlen(a) mfree(a) end lit[0]'))
    Run-Native (Write-Fixture early ($free+'p=mptr(a) answer=lit[42] pwq(p,answer) v=prq(p) mfree(a) add(z,v)'))
    $mixed='r4 region[nll] life[a:a] um:m bsh1 :u lit[8] mnew0 msetlen10 call001 mlen3 mfree1 lit[42]'
    Run-Native (Write-Fixture mixed $mixed)
    Expect-Reject E_REGION_BORROW (Write-Fixture mixedbad ($mixed.Replace('mlen3 mfree1','mfree1 mlen3')))
    $chain='r4 region[nll] life[a,b,c,d,e,f,g,h,i,j,k,l;k>l,j>k,i>j,h>i,g>h,f>g,e>f,d>e,c>d,b>c,a>b:l] mmmmmmmmmmmm:m bsh0 :u lit[42]'
    Run-Native (Write-Fixture chain $chain)
    Expect-Reject E_REGION_LIFETIME (Write-Fixture broken ($chain.Replace('e>f,','')))
    $proj=Get-Content examples/p7_project.rn -Raw
    Expect-Reject E_TRAIT_BOUND (Write-Fixture mismatch ($proj.Replace('Filter:0:u','Filter:0:b')))
    Expect-Reject E_TRAIT_BOUND (Write-Fixture empty ($proj.Replace('item[Filter:0:u]','').Replace('item[Source:0:u]','')))
    Expect-Reject E_TRAIT_NEGATIVE (Write-Fixture neg ($proj.Replace('require[0:Pipeline+Filter=@Source]','forbid[0:Source=@Filter]')))
    Expect-Reject E_DEFER_UNBOUND (Write-Fixture before 'r4 named region[nll] u:u add(0,0) :u defer(0,later) later=lit[21] lit[42]')
    Expect-Reject E_REGION_LIFETIME (Write-Fixture trailing 'r4 region[nll] :u lit[42] life[a:a]')
    Run-Native (Write-Fixture repeat ($free+'mfree(a) mfree(a) lit[42]'))
    Expect-Reject E_MIR_INVALIDATED (Write-Fixture repeatread ($free+'mfree(a) mfree(a) mlen(a)'))
    $guard=Get-Content examples/p7_guard.rn -Raw
    Run-Native (Write-Fixture guard0 ($guard.Replace('lit[41]','lit[0]'))) 1
    Run-Native (Write-Fixture guard1 ($guard.Replace('lit[41]','lit[1]'))) 2
    Run-Native (Write-Fixture inner ($guard.Replace('defer(0,acc)','tmp=own(n) msetlen(tmp,n) defer(0,acc)').Replace('next=add','v=own(n) msetlen(v,n) next=add')))
    $race=Get-Content examples/p7_race.rn -Raw
    Run-Native (Write-Fixture tied ($race.Replace('lit[9]','lit[1]'))) 7
    Run-Native (Write-Fixture swap ($race.Replace('(slow,fast)','(fast,slow)')))
    Run-Native (Write-Fixture twice ($race.Replace(':u race_on(slow,fast)',':u a=race_on(slow,fast) b=race_on(slow,fast) add(a,b)'))) 84
    $join=Get-Content examples/p7_join.rn -Raw
    Run-Native (Write-Fixture high ($join.Replace('lit[61]','lit[9223372036854775827]').Replace(':u join_on(left,right,0)',':u both=join_on(left,right,0) n=lit[63] shr(both,n)'))) 1
    Expect-Reject E_ASYNC_SYNTAX (Write-Fixture nofn ($join.Replace('left,right,0','left,right')))
    Expect-Reject E_ASYNC_SYNTAX (Write-Fixture unknown ($race.Replace('slow,fast','missing,fast')))
    $proof=& $rc prove --equiv-affine examples/p7_affine.rn|ConvertFrom-Json
    Assert-Result (!$LASTEXITCODE -and $proof.method -eq 'affine-basis' -and $proof.patterns -eq 3 -and $proof.status -eq 'PROVED') 'affine basis'
    Assert-Result ($proof.source_sha256 -eq (Get-FileHash examples/p7_affine.rn).Hash) 'source binding'
    foreach ($case in @(
        'r4 u:u lit[18446744073709551615] add01 lit[1] add23 u:u lit[0] add01',
        'r4 u:u lit[64] shl01 u:u lit[0]',
        'r4 u:u lit[63] shl01 u:u lit[9223372036854775808] mul01'
    )){
        $s=Write-Fixture wrap $case
        $pr=& $rc prove --equiv-affine $s|ConvertFrom-Json
        Assert-Result (!$LASTEXITCODE -and $pr.status -eq 'PROVED') $case
    }
    foreach ($case in 'r4 u:u mul00 u:u add00','r4 u:u shl00 u:u add00','r4 u:u xor00 u:u sub00'){
        $s=Write-Fixture invalid $case
        $msg=& $rc prove --equiv-affine $s
        Assert-Result ($LASTEXITCODE -and $msg -match 'E_EQUIV_UNSUPPORTED') $case
    }
    $s=Write-Fixture wrong 'r4 uu:u add01 uu:u add00'
    $pr=& $rc prove --equiv-affine $s|ConvertFrom-Json
    Assert-Result ($LASTEXITCODE -and $pr.err.code -eq 'E_EQUIV_COUNTEREXAMPLE' -and $pr.unit_arg_1based -eq 1 -and $pr.left -eq 1 -and $pr.right -eq 2) 'basis witness'
    foreach ($op in 'shr','shl') {
        $s=Write-Fixture "wide$op" "r4 :u lit[42] lit[64] $($op)01"
        Run-Native $s 0
        $code=[IO.File]::ReadAllBytes("$pwd/$dir/wide$op-opt.exe")
        Assert-Result ([BitConverter]::ToString($code,512,150) -notmatch '48-83-F9-40-72') 'constant shift was not folded'
    }
    "PASS phase7 run=$($stats.run) reject=$($stats.reject) check=$($stats.check)"
} finally {Pop-Location}
