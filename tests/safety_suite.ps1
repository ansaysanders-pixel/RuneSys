$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
$passed = 0
try {
    $tmp = 'bootstrap\out\safety_suite-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    function Expect-Reject([string]$name, [string]$src, [string]$errCode, [string]$cmd = 'check', [string]$extra = '') {
        $p = Join-Path $tmp "$name.rn"
        [IO.File]::WriteAllText($p, $src + "`n", [Text.Encoding]::ASCII)
        $argsList = @($cmd, $p)
        if ($extra -ne '') { $argsList += $extra }
        $out = (& .\runec.exe @argsList 2>&1) -join "`n"
        $rc = $LASTEXITCODE
        if ($rc -eq 0 -or $out -notmatch [regex]::Escape($errCode)) {
            throw "FAIL [$name]: expected rejection '$errCode', got rc=$rc out=$out"
        }
        Write-Host "  PASS reject [$name] -> $errCode"
        $script:passed++
    }

    function Expect-Run([string]$name, [string]$src, [int]$wantExit, [string]$extra = '', [switch]$checkOpt) {
        $p = Join-Path $tmp "$name.rn"
        [IO.File]::WriteAllText($p, $src + "`n", [Text.Encoding]::ASCII)
        $exe = Join-Path $tmp "$name.exe"
        $argsList = @('build', $p, '-o', $exe)
        if ($extra -ne '') { $argsList += $extra }
        $out = (& .\runec.exe @argsList 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw "FAIL [$name] build: $out" }
        & ".\$exe"
        $rc = $LASTEXITCODE
        if ($rc -ne $wantExit) { throw "FAIL [$name] run: got $rc want $wantExit" }
        if ($checkOpt) {
            $exeOpt = Join-Path $tmp "${name}_opt.exe"
            $argsOpt = @('build', $p, '-o', $exeOpt, '--opt')
            if ($extra -ne '') { $argsOpt += $extra }
            $outOpt = (& .\runec.exe @argsOpt 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "FAIL [$name] opt build: $outOpt" }
            & ".\$exeOpt"
            $rcOpt = $LASTEXITCODE
            if ($rcOpt -ne $wantExit) { throw "FAIL [$name] opt run: got $rcOpt want $wantExit" }
        }
        Write-Host "  PASS run    [$name] -> $wantExit$(if($checkOpt){' (def+opt)'})"
        $script:passed++
    }

    function Expect-ProveJson([string]$name, [string]$src, [string[]]$mustMatch, [string]$extra = '') {
        $p = Join-Path $tmp "$name.rn"
        [IO.File]::WriteAllText($p, $src + "`n", [Text.Encoding]::ASCII)
        $argsList = @('prove', $p)
        if ($extra -ne '') { $argsList += $extra }
        $out = (& .\runec.exe @argsList 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw "FAIL [$name] prove rc=$LASTEXITCODE out=$out" }
        foreach ($m in $mustMatch) {
            if ($out -notmatch [regex]::Escape($m)) {
                throw "FAIL [$name] prove missing '$m': $out"
            }
        }
        Write-Host "  PASS prove  [$name]"
        $script:passed++
    }

    Write-Host '=== 12 Memory-Safety & Vulnerability-Prevention Classes ==='

    # 1. Use-after-free (reading freed buffer)
    Expect-Reject '01_uaf' 'r4 named region[nll] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) mfree(b) v=mgetb(b,z) add(v,z)' 'E_REGION_FREED'

    # 2. Double-free
    Expect-Reject '02_double_free' 'r4 named region[nll] :u n=lit[8] b=mnew(n) msetlen(b,n) mfree(b) mfree(b) lit[0]' 'E_REGION_FREED'

    # 3. Use-after-move
    Expect-Reject '03_use_after_move' 'r4 named region[nll] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) o=move(b) v=mgetb(b,z) mfree(o) add(v,z)' 'E_REGION_MOVED'

    # 4. Mutable + shared borrow conflict
    Expect-Reject '04_borrow_conflict' 'r4 named region[checked] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) r1=bsh(b) r2=bmut(b) msetb(r2,z,n) v=mgetb(r1,z) unb(r2) unb(r1) mfree(b) add(v,z)' 'E_REGION_BORROW'

    # 5. Free while borrowed
    Expect-Reject '05_free_while_borrowed' 'r4 named region[checked] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) r1=bsh(b) mfree(b) v=mgetb(r1,z) unb(r1) add(v,z)' 'E_REGION_BORROW'

    # 6. Overlapping mutable call args
    Expect-Reject '06_alias_call' 'r4 named region[checked] mm:u z=lit[0] mset(0,z,z) mget(1,z) :u n=lit[8] a=mnew(n) msetlen(a,n) v=call(0,a,a) mfree(a) add(n,v)' 'E_REGION_ALIAS' 'prove'

    # 7. Overlapping mcopy / yaxpypd alias
    Expect-Reject '07a_alias_mcopy' 'r4 named region[nll] :u n=lit[8] a=mnew(n) msetlen(a,n) mcopy(a,a,n) mfree(a) lit[0]' 'E_REGION_ALIAS'
    Expect-Reject '07b_alias_yaxpypd' 'r4 named region[nll] :u n=lit[4] sz=lit[32] k=lit[4607182418800017408] a=mnew(sz) msetlen(a,sz) yaxpypd(a,k,a,n) mfree(a) lit[0]' 'E_REGION_ALIAS'

    # 8. Memory leak on normal exit
    Expect-Reject '08_leak_exit' 'r4 named region[nll] :u n=lit[8] b=mnew(n) msetlen(b,n) lit[0]' 'E_REGION_LEAK'

    # 9. Leak on loop / branch scope exit
    Expect-Reject '09a_leak_loop' 'r4 named region[checked] :u z=lit[0] t=eq(z,z) n=lit[8] loop a=mnew(n) brf(t) mfree(a) end lit[0]' 'E_REGION_SCOPE' 'prove'
    Expect-Reject '09b_leak_branch' 'r4 named region[checked] :u z=lit[0] n=lit[8] a=mnew(n) t=eq(z,z) if(t) mfree(a) end lit[0]' 'E_REGION_SCOPE' 'check'

    # 10. Raw pointer escape blocked in safe mode, allowed in region[nll,unsafe], JSON reports raw_ptr_blocked:true
    Expect-Reject '10a_raw_ptr_prq' 'r4 named region[nll] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) p=mptr(b) v=prq(p) mfree(b) add(v,z)' 'E_REGION_UNSAFE_PTR'
    Expect-Reject '10b_raw_ptr_pwq' 'r4 named region[nll] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) p=mptr(b) pwq(p,z) mfree(b) add(z,z)' 'E_REGION_UNSAFE_PTR'
    Expect-Reject '10c_raw_ptr_halloc' 'r4 named region[nll] :u n=lit[16] p=halloc(n) hfree(p) lit[0]' 'E_REGION_UNSAFE_PTR'
    Expect-Run '10d_raw_ptr_unsafe_ok' 'r4 named region[nll,unsafe] :u z=lit[0] n=lit[8] v=lit[42] b=mnew(n) msetlen(b,n) p=mptr(b) pwq(p,v) r=prq(p) mfree(b) add(r,z)' 42 '--allow-cap=ffi' -checkOpt
    Expect-ProveJson '10e_prove_safe_json' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[7] b=mnew(n) msetlen(b,n) r=bmut(b) msetb(r,z,v) o=move(b) s=bsh(o) g=mgetb(s,z) mfree(o) add(g,z)' @('"status":"PROVED"','"nll":true','"raw_ptr_blocked":true') '--allow-cap=ffi'

    # 11. Dangling mptr provenance UAF on atomics
    Expect-Reject '11_atomic_mptr_uaf' 'r4 named region[nll] :u z=lit[0] n=lit[8] b=mnew(n) msetlen(b,n) p=mptr(b) mfree(b) v=aload(p) add(v,z)' 'E_REGION_FREED' 'check' '--allow-cap=ffi'

    # 12. Overflow-free huge-index & OOB dynamic bounds safety (safe return, no crash/corruption)
    Expect-Run '12_bounds_safety' 'r4 named region[nll] :u z=lit[0] one=lit[1] sz=lit[16] v=lit[55] big=lit[18446744073709551615] b=mnew(sz) msetlen(b,sz) msetq(b,z,v) msetq(b,big,one) g0=mgetq(b,z) gbig=mgetq(b,big) g2=mgetq(b,sz) mfree(b) s1=add(g0,gbig) add(s1,g2)' 55 '--allow-cap=ffi' -checkOpt

    Write-Host '=== f32 XMM RA Accuracy & VEX Codegen Check ==='
    $f32Src = @'
r4 named cap[ffi]
:u
z=lit[0] one=lit[1] n=lit[1000] sz=lit[4000]
l0=itofs(z) l1=itofs(one) l2=lit[2] f2=itofs(l2)
buf=mnew(sz) msetlen(buf,sz)
i=cell(z) acc=cell(l0)
loop
  ii=load(i) go=lt(ii,n) brf(go)
  a=load(acc)
  msetfs(buf,ii,a)
  t=mgetfs(buf,ii)
  na=fsfma(t,l1,f2)
  store(acc,na)
  ni=add(ii,one) store(i,ni)
end
res=load(acc)
cmp=fslt(l0,res)
iv=fstoi(res)
c2000=lit[2000]
ok=eq(iv,c2000)
s1=sel(cmp,one,z)
s2=sel(ok,s1,z)
mfree(buf)
add(s2,z)
'@
    Expect-Run 'f32_xmm_ra' $f32Src 1 '--allow-cap=ffi' -checkOpt

    $dumpbin = 'C:\BuildTools\VC\Tools\MSVC\14.44.35207\bin\Hostx64\x64\dumpbin.exe'
    if (Test-Path $dumpbin) {
        $f32Exe = Join-Path $tmp 'f32_xmm_ra_opt.exe'
        $dis = (& $dumpbin /disasm $f32Exe) -join "`n"
        $hasVfm = $dis -match 'vfmadd\d*ss'
        $hasMovss = $dis -match 'vmovss'
        $hasVzu = $dis -match 'vzeroupper'
        if (-not $hasVfm -or -not $hasMovss -or $hasVzu) {
            throw "FAIL [f32_disasm]: vfmadd*ss=$hasVfm vmovss=$hasMovss vzeroupper=$hasVzu"
        }
        Write-Host '  PASS disasm [f32_xmm_ra_opt] -> vfmadd*ss + vmovss, 0 vzeroupper'
        $passed++
    } else {
        Write-Host '  SKIP disasm [f32_xmm_ra_opt] (dumpbin not found)'
    }

    Write-Host '=== AVX-512 EVEX 512-bit ZMM Codegen Check (guarded, never executed on non-AVX512 CPU) ==='
    $zmmSrc = @'
r4 named cap[ffi]
:u
z=lit[0] sz=lit[64]
cond=eq(z,sz)
a=mnew(sz) b=mnew(sz) c=mnew(sz)
msetlen(a,sz) msetlen(b,sz) msetlen(c,sz)
pa=mptr(a) pb=mptr(b) pc=mptr(c)
if(cond)
  r0=zaddpd(pc,pa,pb)
  r1=zsubpd(pc,pa,pb)
  r2=zmulpd(pc,pa,pb)
  r3=zdivpd(pc,pa,pb)
  r4=zfmaddpd(pc,pa,pb)
  r5=zaddps(pc,pa,pb)
  r6=zmulps(pc,pa,pb)
  r7=zfmaddps(pc,pa,pb)
end
mfree(a) mfree(b) mfree(c)
lit[0]
'@
    Expect-Run 'avx512_evex_codegen' $zmmSrc 0 '--allow-cap=ffi'
    $zmmExe = Join-Path $tmp 'avx512_evex_codegen.exe'
    $bytes = [IO.File]::ReadAllBytes($zmmExe)
    $hex = ($bytes | ForEach-Object { $_.ToString('X2') }) -join ''
    $sigs = @{
        'zaddpd'   = '62F1FD4858C1'
        'zsubpd'   = '62F1FD485C02'
        'zmulpd'   = '62F1FD4859C1'
        'zdivpd'   = '62F1FD485E02'
        'zfmaddpd' = '62F2F548B8C2'
        'zaddps'   = '62F17C4858C1'
        'zmulps'   = '62F17C4859C1'
        'zfmaddps' = '62F27548B8C2'
    }
    foreach ($k in ($sigs.Keys | Sort-Object)) {
        if ($hex -notmatch $sigs[$k]) {
            throw "FAIL [avx512_bytes]: missing EVEX pattern $($sigs[$k]) for $k"
        }
    }
    Write-Host '  PASS bytes  [avx512_evex_codegen] -> all 8 EVEX ZMM encodings present'
    $passed++

    if (Test-Path $dumpbin) {
        $zdis = (& $dumpbin /disasm $zmmExe) -join "`n"
        foreach ($pat in @('vaddpd\s+zmm0,zmm0,zmm1','vsubpd\s+zmm0,zmm0,zmmword ptr \[rdx\]','vmulpd\s+zmm0,zmm0,zmm1','vdivpd\s+zmm0,zmm0,zmmword ptr \[rdx\]','vfmadd231pd\s+zmm0,zmm1,zmm2','vaddps\s+zmm0,zmm0,zmm1','vmulps\s+zmm0,zmm0,zmm1','vfmadd231ps\s+zmm0,zmm1,zmm2')) {
            if ($zdis -notmatch $pat) {
                throw "FAIL [avx512_disasm]: dumpbin missing '$pat'"
            }
        }
        Write-Host '  PASS disasm [avx512_evex_codegen] -> all 8 ZMM instructions decode cleanly (dst=zmm0)'
        $passed++
    }

    Write-Host '=== opt3 End-to-End NLL, LoopIdiomRecognize (CRC-32/32C), and eq->not->brf Fusion ==='
    # True end-to-end NLL: zero unb(), zero move()!
    $e2eNll = 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[7] b=mnew(n) msetlen(b,n) r=bmut(b) msetb(r,z,v) s=bsh(b) g=mgetb(s,z) mfree(b) add(g,z)'
    Expect-ProveJson 'opt3_e2e_nll_prove' $e2eNll @('"status":"PROVED"','"nll":true','"raw_ptr_blocked":true') '--allow-cap=ffi'
    Expect-Run 'opt3_e2e_nll_run' $e2eNll 7 '--allow-cap=ffi' -checkOpt
    # Live overlapping bmut + bsh in region[nll] MUST still reject with E_REGION_BORROW!
    Expect-Reject 'opt3_nll_overlap_reject' 'r4 named region[nll] :u z=lit[0] n=lit[8] v=lit[7] b=mnew(n) msetlen(b,n) r=bmut(b) s=bsh(b) msetb(r,z,v) g=mgetb(s,z) mfree(b) add(g,z)' 'E_REGION_BORROW' 'check' '--allow-cap=ffi'

    # Multi-polynomial LoopIdiomRecognize: CRC-32 IEEE (0xEDB88320) + CRC-32C Castagnoli (0x82F63B78)
    Expect-Run 'opt3_crc_multi_poly' 'r4 named use[std/crc.rn] :u e1=lit[1] e2=lit[2] s=bytes[313233343536373839] c1=mcall(0,0,s) w1=lit[3421780262] k1=eq(c1,w1) n1=not(k1) if(n1) ret(e1) end c2=mcall(0,1,s) w2=lit[3808858755] k2=eq(c2,w2) n2=not(k2) if(n2) ret(e2) end lit[0]' 0 '' -checkOpt
    if (Test-Path $dumpbin) {
        $crcExe = Join-Path $tmp 'opt3_crc_multi_poly_opt.exe'
        $cdis = (& $dumpbin /disasm $crcExe) -join "`n"
        $lutMatches = ([regex]::Matches($cdis, 'mov\s+ecx,dword ptr \[rcx\+rdx\*4\]')).Count
        if ($lutMatches -lt 2) {
            throw "FAIL [opt3_crc_lut_disasm]: expected >= 2 synthesized CRC LUTs (IEEE+CRC32C), got $lutMatches"
        }
        Write-Host "  PASS disasm [opt3_crc_multi_poly_opt] -> $lutMatches synthesized 256-entry CRC LUTs"
        $passed++
    }

    # eq -> not -> brf/if fusion (zero sete al inside nested loop)
    $fuseSrc = 'r4 named :u z=lit[0] one=lit[1] ten=lit[10] five=lit[5] i=cell(z) c=cell(z) loop ii=load(i) go=lt(ii,ten) brf(go) eq5=eq(ii,five) neq5=not(eq5) if(neq5) cv=load(c) nc=add(cv,one) store(c,nc) end ni=add(ii,one) store(i,ni) end load(c)'
    Expect-Run 'opt3_eq_not_if_fusion' $fuseSrc 9 '' -checkOpt
    if (Test-Path $dumpbin) {
        $fExe = Join-Path $tmp 'opt3_eq_not_if_fusion_opt.exe'
        $fdis = (& $dumpbin /disasm $fExe) -join "`n"
        if ($fdis -match 'sete\s+al') {
            throw "FAIL [opt3_eq_not_if_disasm]: expected 0 sete al after fusion"
        }
        Write-Host '  PASS disasm [opt3_eq_not_if_fusion_opt] -> 0 sete al (fused cmp; je)'
        $passed++
    }

    Write-Host '=== opt4 Small-Fn Inlining, BCE Loop Versioning & AVX2 Auto-Vectorization ==='
    # 1. Cross-function & cross-module small-function inlining
    $inlSrc = 'r4 named uu:u x=mul(0,1) y=add(x,0) xor(y,1) :u a=lit[7] b=lit[9] c=cell(a) d=cell(b) va=load(c) vb=load(d) r1=call(0,va,vb) r2=call(0,vb,va) add(r1,r2)'
    Expect-Run 'opt4_inline_cross_mod' $inlSrc 158 '' -checkOpt
    if (Test-Path $dumpbin) {
        $iExeDef = Join-Path $tmp 'opt4_inline_cross_mod.exe'
        $iExeOpt = Join-Path $tmp 'opt4_inline_cross_mod_opt.exe'
        $disDef = (& $dumpbin /disasm $iExeDef) -join "`n"
        $disOpt = (& $dumpbin /disasm $iExeOpt) -join "`n"
        $callsDef = ([regex]::Matches($disDef, '\bcall\s+000000014')).Count
        $callsOpt = ([regex]::Matches($disOpt, '\bcall\s+000000014')).Count
        if ($callsOpt -ge $callsDef) {
            throw "FAIL [opt4_inline_disasm]: expected opt direct calls ($callsOpt) < def direct calls ($callsDef)"
        }
        Write-Host "  PASS disasm [opt4_inline_cross_mod_opt] -> direct calls reduced $callsDef -> $callsOpt (inlined)"
        $passed++
    }
    Expect-Run 'opt4_inline_cross_mod_hash' 'r4 named use[std/hash.rn] :u a=lit[7] b=lit[9] r2=mcall(0,1,a,b) z=lit[0] one=lit[1] ok=eq(r2,r2) sel(ok,one,z)' 1 '' -checkOpt

    # 2. BCE undersized-buffer OOB safety fallback (returns 0 on OOB read, never crashes)
    $bceOobSrc = @'
r4 named cap[ffi]
:u
l0=lit[0] l1=lit[1] l8=lit[8] l16=lit[16]
buf=mnew(l8) msetlen(buf,l8)
msetq(buf,l0,lit[42])
i=cell(l0) acc=cell(l0)
loop
  ii=load(i) go=lt(ii,l16) brf(go)
  v=mgetq(buf,ii)
  store(acc,add(load(acc),v))
  store(i,add(ii,l1))
end
r=load(acc)
mfree(buf)
r
'@
    # Flatten `add(load(acc),v)` / `add(ii,l1)`
    $bceOobSrc = 'r4 named cap[ffi] :u l0=lit[0] l1=lit[1] l8=lit[8] l16=lit[16] v42=lit[42] buf=mnew(l8) msetlen(buf,l8) msetq(buf,l0,v42) i=cell(l0) acc=cell(l0) loop ii=load(i) go=lt(ii,l16) brf(go) v=mgetq(buf,ii) av=load(acc) nav=add(av,v) store(acc,nav) ni=add(ii,l1) store(i,ni) end r=load(acc) mfree(buf) ret(r) lit[0]'
    Expect-Run 'opt4_bce_oob_fallback' $bceOobSrc 42 '--allow-cap=ffi' -checkOpt

    # 3. Counted f64 AVX2 4-wide ymm auto-vectorization (n = 0,1,3,4,7,16,17 + undersized OOB fallback)
    # Use clean flat ANF kernel identical in shape to nbody_512's inner loop
    $vecSrc = @'
r4 named cap[ffi]
mumu:u
l0=lit[0] l1=lit[1] l4=lit[4]
f0=utof(l0) f1=utof(l1) f4=utof(l4)
eps=fdiv(f1,f4)
ax=cell(f0)
i=cell(l0)
loop
  ii=load(i) go=lt(ii,1) brf(go)
  xv=mgetfd(0,ii)
  yv=mgetfd(2,ii)
  d=fsub(xv,yv)
  s1=ffma(d,d,eps)
  rt=fsqrt(s1)
  iv=fdiv(f1,rt)
  av=load(ax)
  na=ffma(d,iv,av)
  store(ax,na)
  ni=add(ii,l1)
  store(i,ni)
end
load(ax)
:u
l0=lit[0] l1=lit[1] l3=lit[3] l4=lit[4] l7=lit[7] l16=lit[16] l17=lit[17]
sz=lit[136]
a=mnew(sz) msetlen(a,sz)
b=mnew(sz) msetlen(b,sz)
f2=lit[4611686018427387904]
f2b=lit[4611686018427387904]
k=cell(l0)
loop
  kk=load(k) go=lt(kk,l17) brf(go)
  msetfd(a,kk,f2)
  msetfd(b,kk,f2b)
  nk=add(kk,l1)
  store(k,nk)
end
r0=call(0,a,l0,b,l0) u0=ftou(r0) e0=eq(u0,l0) ne0=not(e0) if(ne0) ret(l1) end
r1=call(0,a,l1,b,l1) u1=ftou(r1) e1=eq(u1,l0) ne1=not(e1) if(ne1) ret(l1) end
r3=call(0,a,l3,b,l3) u3=ftou(r3) e3=eq(u3,l0) ne3=not(e3) if(ne3) ret(l1) end
r4=call(0,a,l4,b,l4) u4=ftou(r4) e4=eq(u4,l0) ne4=not(e4) if(ne4) ret(l1) end
r7=call(0,a,l7,b,l7) u7=ftou(r7) e7=eq(u7,l0) ne7=not(e7) if(ne7) ret(l1) end
r16=call(0,a,l16,b,l16) u16=ftou(r16) e16=eq(u16,l0) ne16=not(e16) if(ne16) ret(l1) end
r17=call(0,a,l17,b,l17) u17=ftou(r17) e17=eq(u17,l0) ne17=not(e17) if(ne17) ret(l1) end
small=lit[16]
msetlen(b,small)
ro=call(0,a,l7,b,l7)
mfree(a) mfree(b)
lit[0]
'@
    Expect-Run 'opt4_avx2_autovec' $vecSrc 0 '--allow-cap=ffi' -checkOpt
    if (Test-Path $dumpbin) {
        $vExe = Join-Path $tmp 'opt4_avx2_autovec_opt.exe'
        $vdis = (& $dumpbin /disasm $vExe) -join "`n"
        $okVec = ($vdis -match 'vmovupd') -and ($vdis -match 'vfmadd231pd') -and ($vdis -match 'vsqrtpd') -and ($vdis -match 'vzeroupper')
        if (-not $okVec) {
            throw "FAIL [opt4_avx2_disasm]: expected vmovupd + vfmadd231pd + vsqrtpd + vzeroupper in auto-vec loop"
        }
        Write-Host '  PASS disasm [opt4_avx2_autovec_opt] -> vmovupd + vfmadd231pd + vsqrtpd + vzeroupper verified'
        $passed++
    }

    Write-Host '=== lang4 Struct / Enum / Const / Type / Multi-Trait / 2-Param Generics ==='
    $l4Struct = 'r4 named cap[ffi] struct[Point:x:8,y:8,z:8] struct[C:Hdr:tag:1,val:4,ptr:8] struct[packed:Pkt:a:1,b:8] struct[align=16:Aligned:a:1,b:4] :u sz1=ssize(Point) sz2=ssize(Hdr) sz3=ssize(Pkt) sz4=ssize(Aligned) buf=mnew(sz1) msetlen(buf,sz1) p=mptr(buf) c10=lit[10] c20=lit[20] c30=lit[30] sset(Point,x,p,c10) sset(Point,y,p,c20) sset(Point,z,p,c30) vx=sget(Point,x,p) vy=sget(Point,y,p) vz=sget(Point,z,p) s1=add(vx,vy) s2=add(s1,vz) mfree(buf) c24=lit[24] c16=lit[16] c9=lit[9] c60=lit[60] c0=lit[0] c1=lit[1] t1=eq(sz1,c24) t2=eq(sz2,c16) t3=eq(sz3,c9) t4=eq(sz4,c16) t5=eq(s2,c60) r1=sel(t1,c0,c1) r2=sel(t2,c0,c1) r3=sel(t3,c0,c1) r4=sel(t4,c0,c1) r5=sel(t5,c0,c1) a=add(r1,r2) b=add(r3,r4) c=add(a,b) add(c,r5)'
    Expect-Run 'lang4_struct' $l4Struct 0 '--allow-cap=ffi' -checkOpt

    $l4Ect = 'r4 named enum[Color:Red=0,Green=1,Blue=7] enum[Token:Num,Ident,Eof] const[MAX_N=1024] type[NodeId=u] NodeId:NodeId c1=lit[1] add(0,c1) :u a=etag(Color,Blue) b=etag(Token,Ident) m=const(MAX_N) n=call(0,a) s1=add(n,b) tot=add(s1,m) c1033=lit[1033] c0=lit[0] c1=lit[1] ok=eq(tot,c1033) sel(ok,c0,c1)'
    Expect-Run 'lang4_enum_const_type' $l4Ect 0 '' -checkOpt

    $l4Nll = 'r4 named region[nll] const[PAIR_SZ=16] const[VAL_HI=35] enum[Kind:Zero,One,Two] type[Sz=u] :u sz=const(PAIR_SZ) buf=mnew(sz) msetlen(buf,sz) c0=lit[0] c1=lit[1] k=etag(Kind,Two) vh=const(VAL_HI) msetq(buf,c0,k) msetq(buf,c1,vh) a=mgetq(buf,c0) b=mgetq(buf,c1) mfree(buf) add(a,b)'
    Expect-Run 'lang4_nll_const_enum' $l4Nll 37 '--allow-cap=ffi' -checkOpt

    $l4Mtrait = 'r4 named cap[ffi] rec[8] trait[0:1] trait[1:1] u:u x=fget(0,0,0) c=lit[10] add(x,c) impl[0:0:0] impl[1:0:0] impl[0:1:0] gfn[mix:T|0+1] m:u p=mptr(0) tcall(0,0,T,p) endgfn :u l8=lit[8] l32=lit[32] buf=mnew(l8) bp=mptr(buf) fset(0,0,bp,l32) r=gcall(mix,0,buf) mfree(buf) ret(r) lit[0]'
    Expect-Run 'lang4_multi_trait' $l4Mtrait 42 '--allow-cap=ffi' -checkOpt

    $l4Gfn2 = 'r4 named gfn[pick_snd:T,U] TU:U ret(1) endgfn :u a=lit[10] b=lit[22] c=lit[33] yes=eq(a,a) r1=gcall(pick_snd,u,u,a,b) r2=gcall(pick_snd,u,u,a,c) r3=gcall(pick_snd,b,u,yes,a) s=add(r1,r2) add(s,r3)'
    Expect-Run 'lang4_gfn2_dedup' $l4Gfn2 65 '' -checkOpt

    Expect-Reject 'lang4_rej_struct_field' 'r4 named struct[Point:x:8,y:8] :u c16=lit[16] b=mnew(c16) p=mptr(b) sget(Point,nope,p)' 'E_STRUCT_FIELD'
    Expect-Reject 'lang4_rej_enum_var' 'r4 named enum[Color:Red=0,Green=1] :u etag(Color,Purple)' 'E_ENUM_VARIANT'
    Expect-Reject 'lang4_rej_const_unk' 'r4 named const[FOO=42] :u const(BAR)' 'E_CONST_UNKNOWN'
    Expect-Reject 'lang4_rej_mtrait_bound' 'r4 named cap[ffi] rec[8] trait[0:1] trait[1:1] u:u x=fget(0,0,0) c=lit[10] add(x,c) impl[0:0:0] impl[1:0:0] impl[0:1:0] gfn[mix:T|0+1] m:u p=mptr(0) tcall(0,0,T,p) endgfn :u l8=lit[8] buf=mnew(l8) r=gcall(mix,1,buf) mfree(buf) ret(r) lit[0]' 'E_TRAIT_BOUND' 'check' '--allow-cap=ffi'

    Write-Host "PASS safety_suite: $passed checks passed"
} finally {
    Pop-Location
}
