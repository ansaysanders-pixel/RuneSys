# Pure native Phase 3 regression suite (zero rustc, Cargo, or network required).
param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc = (Resolve-Path -LiteralPath $Compiler).Path
    $dir = 'bootstrap/out/phase3_test_' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force $dir | Out-Null
    $stats = @{ native = 0; reject = 0; prove = 0; pkg = 0; mir = 0 }

    function Write-Src([string]$name, [string]$src) {
        $p = Join-Path $dir "$name.rn"
        [IO.File]::WriteAllText($p, $src, [System.Text.ASCIIEncoding]::new())
        return $p
    }

    function Test-Native([string]$name, [int]$want, [string]$path, [string]$caps = '', [switch]$Prove, [string]$ProveKey = '', [string]$OptMarker = '') {
        $capArgs = @()
        if ($caps) { $capArgs = @("--allow-cap=$caps") }
        $chk = & $rc check $path @capArgs 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "[$name] check failed: $chk" }
        if ($Prove) {
            $prRaw = & $rc prove $path @capArgs 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "[$name] prove failed: $prRaw" }
            $pr = $prRaw | ConvertFrom-Json
            if ($pr.status -ne 'PROVED') { throw "[$name] expected PROVED got $prRaw" }
            if ($ProveKey -and $prRaw -notmatch $ProveKey) { throw "[$name] missing $ProveKey in $prRaw" }
            $stats.prove++
        }
        foreach ($mode in 'def', 'opt') {
            $exe = Join-Path $dir "$name-$mode.exe"
            $opts = @()
            if ($mode -eq 'opt') { $opts += '--opt' }
            $bld = & $rc build $path -o $exe @opts @capArgs 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0 -or !(Test-Path $exe)) { throw "[$name] $mode build failed: $bld" }
            $proc = Start-Process -FilePath $exe -WindowStyle Hidden -PassThru
            try {
                if (!$proc.WaitForExit(5000)) { $proc.Kill(); throw "[$name] $mode timeout" }
                if ($proc.ExitCode -ne $want) { throw "[$name] $mode exit=$($proc.ExitCode) want=$want" }
            } finally { $proc.Dispose() }
            if ($mode -eq 'opt' -and $OptMarker) {
                $hex = [BitConverter]::ToString([IO.File]::ReadAllBytes($exe)).Replace('-', '')
                if ($hex -notmatch $OptMarker) { throw "[$name] opt missing marker $OptMarker" }
            }
            $stats.native++
        }
    }

    function Test-Reject([string]$name, [string]$src, [string]$code, [string]$caps = '', [switch]$UseMir) {
        $p = Write-Src $name $src
        $capArgs = @()
        if ($caps) { $capArgs = @("--allow-cap=$caps") }
        $cmd = if ($UseMir) { 'mir' } else { 'check' }
        $out = & $rc $cmd $p @capArgs 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0 -or $out -notmatch [regex]::Escape($code)) {
            throw "[$name] expected $code, got exit=$LASTEXITCODE out=$out"
        }
        $stats.reject++
    }

    # --- Phase 3A: Unified MIR CFG, Trait solver, multi-root soundness, iterators, dynamic stride, generic pkg ---
    $mirOut = (& $rc mir 'examples/mir_cfg.rn' --allow-cap=ffi 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "runec mir failed: $mirOut" }
    $mirJson = $mirOut | ConvertFrom-Json
    if (!$mirJson.ok -or $mirJson.mir -ne 1 -or $mirJson.nodes.Count -lt 5) { throw "bad mir JSON: $mirOut" }
    $stats.mir++
    $mirLoans = (& $rc mir 'examples/loans.rn' --allow-cap=ffi 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $mirLoans -notmatch '"live_in"') { throw "mir loans missing live_in: $mirLoans" }
    $stats.mir++
    # Phase 7 includes cap headers, but r1 still has its own SSA path.
    Test-Reject 'mir_non_region' 'r1 x:u sum0' 'E_MIR_REGION' '' -UseMir
    $withCap = Write-Src 'mir_cap' 'r4 named cap[ffi] :u lit[0]'
    $capGraph = & $rc mir $withCap --allow-cap=ffi | ConvertFrom-Json
    if ($LASTEXITCODE -or $capGraph.nodes[0].type -ne 'u') { throw 'missing typed MIR with cap header' }
    $stats.mir++
    $scalar = & $rc mir examples/p5_arith.rn | ConvertFrom-Json
    if ($LASTEXITCODE -or $scalar.domain -ne 'scalar' -or $scalar.nodes.Count -ne 5) { throw 'scalar MIR missing' }

    Test-Native 'mir_cfg' 42 'examples/mir_cfg.rn' 'ffi' -Prove -ProveKey '"live_word_checks":'
    $elseP = Write-Src 'p3a_else' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) mset(a,z,v) b=bsh(a) yes=eq(z,z) if(yes) mget(b,z) else mset(a,z,v) end x=mget(a,z) mfree(a) add(x,z)'
    Test-Native 'p3a_else' 42 $elseP 'ffi' -Prove -ProveKey '"branch_joins":1'
    $singleP = Write-Src 'p3a_single' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) mset(a,z,v) b=bsh(a) yes=eq(z,z) if(yes) mget(b,z) end mset(a,z,v) x=mget(a,z) mfree(a) add(x,z)'
    Test-Native 'p3a_single' 42 $singleP 'ffi' -Prove -ProveKey '"mir_passes":'
    $aftP = Write-Src 'p3a_afterloop' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) b=bsh(a) yes=eq(z,n) loop brf(yes) mget(b,z) end mset(a,z,v) mfree(a) lit[42]'
    Test-Native 'p3a_afterloop' 42 $aftP 'ffi' -Prove -ProveKey '"live_word_checks":'

    Test-Reject 'p3a_conflict' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) b=bsh(a) yes=eq(z,z) if(yes) mset(a,z,v) end x=mget(b,z) mfree(a) add(x,z)' 'E_REGION_BORROW' 'ffi'
    Test-Reject 'p3a_branchbad' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) mset(a,z,v) b=bsh(a) yes=eq(z,z) if(yes) mset(a,z,v) else mset(a,z,v) mget(b,z) end x=mget(a,z) mfree(a) add(x,z)' 'E_REGION_BORROW' 'ffi'
    Test-Reject 'p3a_loops' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[42] a=mnew(n) msetlen(a,n) b=bsh(a) yes=eq(z,n) loop brf(yes) mget(b,z) mset(a,z,v) end mfree(a) lit[42]' 'E_REGION_BORROW' 'ffi'

    $ruleP = Write-Src 'p3a_rule' 'r4 named cap[ffi] rec[8] trait[0:1] trait[1:1] trait[2:1] super[1:0] super[2:1] blanket[2:0+1:0?1=u] blanket_item[1:0:u] require[0:0+1+2] blanket[1:0:0] u:u add(0,0) impl[0:0:0] :u v=lit[21] tcall(2,0,0,v)'
    Test-Native 'p3a_rule' 42 $ruleP 'ffi'
    Test-Reject 'p3a_miss' 'r4 named cap[ffi] rec[8] trait[0:1] trait[1:1] trait[2:1] super[1:0] super[2:1] blanket[2:0+1:0?1=b] blanket_item[1:0:u] require[0:0+1+2] blanket[1:0:0] u:u add(0,0) impl[0:0:0] :u v=lit[21] tcall(2,0,0,v)' 'E_TRAIT_BOUND' 'ffi'
    Test-Reject 'p3a_neg' 'r4 named cap[ffi] rec[8] trait[0:1] trait[1:1] trait[2:1] super[1:0] super[2:1] blanket[2:0+1:0?1=u] blanket_item[1:0:u] forbid[0:0+1+2] blanket[1:0:0] u:u add(0,0) impl[0:0:0] :u v=lit[21] tcall(2,0,0,v)' 'E_TRAIT_NEGATIVE' 'ffi'

    $lifeP = Write-Src 'p3a_life' 'r4 region[nll] life[a,b:_] mm:m bsh1 :u lit[8] lit[0] lit[42] mnew0 msetlen30 mset312 mnew0 msetlen60 call063 mget81 mfree3 mfree6 add91'
    Test-Native 'p3a_life' 42 $lifeP 'ffi' -Prove -ProveKey '"lifetime_contracts":1'
    $nokP = Write-Src 'p3a_nestedok' 'r4 region[nll] life[a,b:a+b] mmb:m bsh0 bsh1 if2 ret3 end bsh1 m:m bsh0 :u lit[8] lit[0] lit[42] lit[1] eq13 mnew0 msetlen50 mset512 mnew0 msetlen80 mset812 call0584 call1(11) mget(12)1 mfree8 mfree5 add(13)1'
    Test-Native 'p3a_nestedok' 42 $nokP 'ffi' -Prove -ProveKey '"returned_loans":2'
    Test-Reject 'p3a_nestedcall' 'r4 region[nll] life[a,b:a+b] mmb:m bsh0 bsh1 if2 ret3 end bsh1 m:m bsh0 :u lit[8] lit[0] lit[42] lit[1] eq13 mnew0 msetlen50 mset512 mnew0 msetlen80 mset812 call0584 call1(11) mfree8 mget(12)1 mfree5 add(14)1' 'E_REGION_BORROW' 'ffi'
    Test-Reject 'p3a_nestedref' 'r4 region[nll] life[a,b:a+b] mmb:m bsh0 bsh1 if2 ret3 end bsh1 m:m bsh0 :u lit[8] lit[0] lit[42] lit[1] eq13 mnew0 msetlen50 mset512 mnew0 msetlen80 mset812 call0584 bsh(11) mfree8 mget(12)1 mfree5 add(14)1' 'E_REGION_BORROW' 'ffi'
    Test-Reject 'p3a_shortroot' 'r4 region[nll] life[a,b:a+b] mmb:m bsh0 bsh1 if2 ret3 end bsh1 m:m bsh0 :u lit[8] lit[0] lit[42] lit[1] eq13 mnew0 msetlen50 mset512 mnew0 msetlen81 lit[0] call0584 mget(11)1 mfree8 mfree5 add(12)1' 'E_REGION_BOUNDS' 'ffi'

    $adpP = Write-Src 'p3a_adapt' 'r4 named closure[plus(i,x):u] add(i,x) endclosure :u n=lit[12] two=lit[2] three=lit[3] iter[range:n|skip(two)|step_by(three)|enumerate(plus)|sum]'
    Test-Native 'p3a_adapt' 32 $adpP

    $dynP = Write-Src 'p3a_dyn' "r4 named u:u n=lit[31] z=lit[0] one=lit[1] sz=lit[2240] a=mnew(sz) msetlen(a,sz) i=cell(z)`nloop j=load(i) c=lt(j,n) brf(c) ia=mul(j,0) ib=add(ia,one) msetd(a,ib,j) inc=add(j,one) store(i,inc) end store(i,z) acc=cell(z)`nloop k=load(i) b=lt(k,n) brf(b) ic=mul(k,0) id=add(ic,one) v=mgetd(a,id) av=load(acc) nv=add(av,v) store(acc,nv) next=add(k,one) store(i,next) end load(acc)`n:u s=lit[3] call(0,s)"
    Test-Native 'p3a_dyn' 465 $dynP '' -OptMarker 'c441796e38c40301223c0801'

    # Native generic package + lockfile generic_sha256
    $pkgDir = Join-Path $dir 'pkg'
    New-Item -ItemType Directory -Force $pkgDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $pkgDir 'math.rn'), 'r4 generic gfn[double:T] T:T add(0,0) endgfn', [System.Text.ASCIIEncoding]::new())
    [IO.File]::WriteAllText((Join-Path $pkgDir 'main.rn'), 'r4 named gen[arithmetic] :u x=lit[21] gcall(double,u,x)', [System.Text.ASCIIEncoding]::new())
    [IO.File]::WriteAllText((Join-Path $pkgDir 'Rune.toml'), "[package]`nname = `"native`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`narithmetic = `"^1.0.0`"`n[registry]`n`"arithmetic@1.2.0`" = `"math.rn`"`n", [System.Text.ASCIIEncoding]::new())
    $pkgExe = Join-Path $pkgDir 'app.exe'
    $pkgOut = & $rc package (Join-Path $pkgDir 'Rune.toml') -o $pkgExe 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or ($pkgOut | ConvertFrom-Json).built -ne $true) { throw "pkg build failed: $pkgOut" }
    $p = Start-Process -FilePath $pkgExe -WindowStyle Hidden -PassThru
    if (!$p.WaitForExit(5000) -or $p.ExitCode -ne 42) { throw "pkg exit=$($p.ExitCode) want=42" }
    $frz = (& $rc freeze (Join-Path $pkgDir 'Rune.toml') 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $frz -notmatch '"generic_sha256":"[0-9a-f]{64}"') { throw "freeze missing generic_sha256: $frz" }
    $stats.pkg++
    [IO.File]::WriteAllText((Join-Path $pkgDir 'bad.rn'), 'r4 :u lit[0]', [System.Text.ASCIIEncoding]::new())
    [IO.File]::WriteAllText((Join-Path $pkgDir 'Rune_bad.toml'), "[package]`nname = `"native`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`narithmetic = `"^1.0.0`"`n[registry]`n`"arithmetic@1.2.0`" = `"bad.rn`"`n", [System.Text.ASCIIEncoding]::new())
    $badPkg = & $rc package (Join-Path $pkgDir 'Rune_bad.toml') -o (Join-Path $pkgDir 'bad.exe') 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0 -or $badPkg -notmatch 'E_GENERIC_MODULE') { throw "expected E_GENERIC_MODULE got $badPkg" }
    $stats.reject++

    # --- Phase 3B: Named traits, auto-capture closures, rev iterator, partial field moves + recursive drop flags ---
    Test-Native 'named_traits' 42 'examples/named_traits.rn' 'ffi'
    $ntGfn = Write-Src 'p3b_nt_gfn' "r4 named cap[ffi] rec[8]`ntrait[Addable:1]`nu:u c=lit[10] add(0,c)`nimpl[Addable:0:0]`ngfn[apply:T|Addable] u:u tcall(Addable,0,T,0) endgfn`n:u v=lit[32] gcall(apply,0,v)"
    Test-Native 'p3b_nt_gfn' 42 $ntGfn 'ffi'
    Test-Reject 'p3b_nt_dup' 'r4 named trait[Foo:1] trait[Foo:1] :u lit[0]' 'E_TRAIT_DUP_DECL'
    Test-Reject 'p3b_nt_unk' 'r4 named trait[Foo:1] impl[Bar:0:0] :u lit[0]' 'E_TRAIT_UNKNOWN'

    Test-Native 'auto_iter' 33 'examples/auto_iter.rn'
    $clC = Write-Src 'p3b_cl_ccall' "r4 named`nclosure[affine(x):u] t=mul(x,scale) add(t,bias) endclosure`n:u scale=lit[5] bias=lit[7] x=lit[7] ccall(affine,x)"
    Test-Native 'p3b_cl_ccall' 42 $clC
    $clB = Write-Src 'p3b_cl_buf' "r4 named cap[ffi]`nclosure[tap(x):u] z=lit[0] mset(buf,z,x) add(x,z) endclosure`n:u n=lit[5] z=lit[0] buf=mnew(n) msetlen(buf,n) s=iter[range:n|map(tap)|sum] last=mget(buf,z) mfree(buf) add(s,last)"
    Test-Native 'p3b_cl_buf' 14 $clB 'ffi'

    $rvQ = Write-Src 'p3b_rev_qword' "r4 named cap[ffi]`n:u sz=lit[40] n=lit[5] k=lit[3] a=mnew(sz) msetlen(a,sz) i0=lit[0] i1=lit[1] i2=lit[2] i3=lit[3] i4=lit[4] v1=lit[1] v2=lit[2] v3=lit[3] v4=lit[4] v5=lit[5] msetq(a,i0,v1) msetq(a,i1,v2) msetq(a,i2,v3) msetq(a,i3,v4) msetq(a,i4,v5) s=iter[qword:a,n|rev|take(k)|sum] mfree(a) ret(s) lit[0]"
    Test-Native 'p3b_rev_qword' 12 $rvQ 'ffi'
    $rvZ = Write-Src 'p3b_rev_zip' "r4 named cap[ffi]`nclosure[add2(;x,y):u add(x,y) endclosure`n:u sz=lit[32] n=lit[4] k=lit[3] a=mnew(sz) msetlen(a,sz) b=mnew(sz) msetlen(b,sz) i0=lit[0] i1=lit[1] i2=lit[2] i3=lit[3] v1=lit[1] v2=lit[2] v3=lit[3] v4=lit[4] w1=lit[10] w2=lit[20] w3=lit[30] w4=lit[40] msetq(a,i0,v1) msetq(a,i1,v2) msetq(a,i2,v3) msetq(a,i3,v4) msetq(b,i0,w1) msetq(b,i1,w2) msetq(b,i2,w3) msetq(b,i3,w4) s=iter[qword:a,n|rev|zip(b)|map(add2)|take(k)|sum] mfree(a) mfree(b) ret(s) lit[0]"
    Test-Native 'p3b_rev_zip' 99 $rvZ 'ffi'

    Test-Native 'partial_move' 42 'examples/partial_move.rn' 'ffi' -Prove -ProveKey '"drop_sites":1'
    Test-Reject 'p3b_pm_dbl' "r4 named region[nll] struct[Inner:val:8] drop_impl[Inner:0] u:u lit[0] struct[Outer:left:Inner,right:Inner] :u p=own_struct(Outer) v=lit[10] sset(Outer,left,p,v) a=smove(Outer,left,p) b=smove(Outer,left,p) lit[0]" 'E_REGION_PARTIAL_MOVE' 'ffi'
    Test-Reject 'p3b_pm_use' "r4 named region[nll] struct[Inner:val:8] drop_impl[Inner:0] u:u lit[0] struct[Outer:left:Inner,right:Inner] :u p=own_struct(Outer) v=lit[10] sset(Outer,left,p,v) a=smove(Outer,left,p) b=sget(Outer,left,p) lit[0]" 'E_REGION_PARTIAL_MOVE' 'ffi'
    Test-Reject 'p3b_pm_wmv' "r4 named region[nll] struct[Inner:val:8] drop_impl[Inner:0] u:u lit[0] struct[Outer:left:Inner,right:Inner] :u p=own_struct(Outer) v=lit[10] sset(Outer,left,p,v) a=smove(Outer,left,p) q=move(p) lit[0]" 'E_REGION_PARTIAL_MOVE' 'ffi'
    Test-Reject 'p3b_pm_lp'  "r4 named region[nll] struct[Inner:val:8] drop_impl[Inner:0] u:u lit[0] struct[Outer:left:Inner,right:Inner] :u p=own_struct(Outer) z=lit[0] v=lit[10] sset(Outer,left,p,v) c=eq(z,v) loop brf(c) a=smove(Outer,left,p) end lit[0]" 'E_REGION_PARTIAL_MOVE' 'ffi'
    Test-Reject 'p3b_pm_jn'  "r4 named region[nll] struct[Inner:val:8] drop_impl[Inner:0] u:u lit[0] struct[Outer:left:Inner,right:Inner] :u p=own_struct(Outer) v=lit[10] sset(Outer,left,p,v) sset(Outer,right,p,v) c=eq(v,v) if(c) a=smove(Outer,left,p) else b=smove(Outer,right,p) end sget(Outer,left,p)" 'E_REGION_PARTIAL_MOVE' 'ffi'

    Write-Host "PASS phase3 native=$($stats.native) reject=$($stats.reject) prove=$($stats.prove) mir=$($stats.mir) pkg=$($stats.pkg)"
} finally { Pop-Location }
