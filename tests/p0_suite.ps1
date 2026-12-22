param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir = 'bootstrap/out/p0-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $stats = @{ native=0; negative=0; proof=0 }

    function Test-Run($src, $want, [string[]]$flags=@('--allow-cap=ffi')) {
        $exe = "$dir/r$($stats.native).exe"
        $out = & $Compiler build $src -o $exe @flags | ConvertFrom-Json
        if ($LASTEXITCODE -or !$out.built) {
            throw "BUILD FAILED for $src ($($flags -join ' ')): $($out.err.code)"
        }
        $p = Start-Process -FilePath ".\$exe" -PassThru -WindowStyle Hidden
        if (!$p.WaitForExit(10000)) { $p.Kill(); throw "TIMEOUT: $src" }
        if ($p.ExitCode -ne $want) { throw "WRONG EXIT for $src ($($flags -join ' ')): got $($p.ExitCode), want $want" }
        $stats.native++
    }

    function Test-Refusal($text, $code, $cmd='check') {
        $path = "$dir/neg.rn"
        Set-Content -LiteralPath $path -Value $text -Encoding ascii
        $raw = & $Compiler $cmd $path --allow-cap=ffi
        $r = $raw | ConvertFrom-Json
        if (!$LASTEXITCODE -or $r.ok -or $r.err.code -ne $code) {
            throw "$cmd expected $code, got '$raw' for: $text"
        }
        $stats.negative++
    }

    function Test-Proof($path) {
        $raw = & $Compiler prove $path --allow-cap=ffi
        $r = $raw | ConvertFrom-Json
        if ($LASTEXITCODE -or $r.status -ne 'PROVED') {
            throw "PROVE failed for $path : $raw"
        }
        $stats.proof++
        return $r
    }

    # 1. union[1,4,8] overlapping fields & rsize == 8
    $unionSrc = @'
r4 cap[ffi] union[1,4,8]
:u lit[0] lit[1] lit[2] lit[8] lit[305419896] lit[120] rsize0 eq63 not7 if8 ret1 end mnew6 mptr9 fset02(10)4 fget00(10) eq(12)5 not(13) if(14) ret2 end mfree9 lit[0]
'@
    Set-Content "$dir/union.rn" $unionSrc -Encoding ascii

    # 2. repr[packed], repr[C], repr[align=32] exact sizes & offsets
    $reprSrc = @'
r4 cap[ffi] repr[packed:1,8,1] repr[C:1,8,1] repr[align=32:1,8,1]
:u lit[0] lit[1] lit[2] lit[3] lit[4] lit[5] lit[6] lit[10] lit[24] lit[32] lit[42] lit[99] lit[7] rsize0 eq(13)7 not(14) if(15) ret1 end rsize1 eq(16)8 not(17) if(18) ret2 end rsize2 eq(19)9 not(20) if(21) ret3 end mnew9 mptr(22) fset00(23)(12) fset01(23)(10) fset02(23)(11) fget00(23) fget01(23) fget02(23) eq(27)(12) not(30) if(31) ret4 end eq(28)(10) not(32) if(33) ret5 end eq(29)(11) not(34) if(35) ret6 end mfree(22) lit[0]
'@
    Set-Content "$dir/repr.rn" $reprSrc -Encoding ascii

    # 3. Call-site generic monomorphization (deduplicated) + trait-bounded devirtualized tcall
    $gfnSrc = @'
r4 named cap[ffi] rec[8] trait[0:1]
u:u x=fget(0,0,0) c=lit[10] add(x,c)
impl[0:0:0]
gfn[id:T] T:T ret(0) endgfn
gfn[apply:T|0] m:u p=mptr(0) tcall(0,0,T,p) endgfn
:u
z=lit[0] e1=lit[1] e2=lit[2] e3=lit[3] e4=lit[4]
l8=lit[8] l42=lit[42] l52=lit[52] l99=lit[99] bt=eq(z,z)
a=gcall(id,u,l42) b=gcall(id,u,l99) c=gcall(id,b,bt)
k1=eq(a,l42) nk1=not(k1) if(nk1) ret(e1) end
k2=eq(b,l99) nk2=not(k2) if(nk2) ret(e2) end
nc=not(c) if(nc) ret(e3) end
buf=mnew(l8) bp=mptr(buf) fset(0,0,bp,l42)
r=gcall(apply,0,buf)
k4=eq(r,l52) nk4=not(k4) if(nk4) ret(e4) end
mfree(buf)
lit[0]
'@
    Set-Content "$dir/gfn.rn" $gfnSrc -Encoding ascii

    # Negative: missing impl for trait bound -> E_TRAIT_BOUND
    $gfnBad = @'
r4 named cap[ffi] rec[8] trait[0:1]
u:u x=fget(0,0,0) ret(x)
impl[0:0:0]
gfn[apply:T|0] m:u p=mptr(0) tcall(0,0,T,p) endgfn
:u
l8=lit[8] buf=mnew(l8)
r=gcall(apply,9,buf)
mfree(buf)
ret(r)
lit[0]
'@

    # 4. region[nll] auto-borrow-end inference (no explicit unb!) + dynamic bounds-checked element ops
    $nllSrc = @'
r4 named region[nll]
mu:u z=lit[0] msetq(0,z,1) mgetq(0,z)
m:u z=lit[0] mgetq(0,z)
:u
z=lit[0] n=lit[16] two=lit[2] v=lit[42]
buf=mnew(n) msetlen(buf,n)
mb=bmut(buf)
r0=call(0,mb,v)
own=move(buf)
sh1=bsh(own)
sh2=bsh(own)
a=call(1,sh1)
b=call(1,sh2)
mfree(own)
d=sub(a,b)
add(d,z)
'@
    Set-Content "$dir/nll.rn" $nllSrc -Encoding ascii

    # 5. region[checked] & region[nll] with AVX2/FMA3 + dynamic typed element buffers
    $regDynSrc = @'
r4 named region[nll]
:u
z=lit[0] one=lit[1] two=lit[2] four=lit[4] l32=lit[32] l16=lit[16]
ba=mnew(l32) bb=mnew(l32)
msetlen(ba,l32) msetlen(bb,l32)
msetfd(ba,z,one) msetfd(bb,z,two)
msetq(ba,one,four)
gv=mgetq(ba,one)
d=ydotpd(ba,bb,four)
yaxpypd(ba,two,bb,four)
mfree(ba) mfree(bb)
sub(gv,four)
'@
    Set-Content "$dir/reg_dyn.rn" $regDynSrc -Encoding ascii

    # 6. Full M2 47-assert suite (self-contained)
    $m2Src = @'
r4 named cap[ffi]
:u
z=lit[0] one=lit[1] two=lit[2] three=lit[3] four=lit[4] five=lit[5] six=lit[6] seven=lit[7] eight=lit[8] nine=lit[9] ten=lit[10] eleven=lit[11]
l15=lit[15] l16=lit[16] l23=lit[23] l32=lit[32] l49=lit[49] l63=lit[63] l64=lit[64] l65=lit[65] l80=lit[80] l110=lit[110] l255=lit[255] l305=lit[305]
l4464=lit[4464] l70000=lit[70000] l4294967305=lit[4294967305] l4294967295=lit[4294967295] l65535=lit[65535] l999=lit[999] lbs=lit[72057594037927936]
e1=lit[1] e2=lit[2] e3=lit[3] e4=lit[4] e5=lit[5] e6=lit[6] e7=lit[7] e8=lit[8] e9=lit[9] e10=lit[10] e11=lit[11] e12=lit[12] e13=lit[13] e14=lit[14] e15=lit[15] e16=lit[16] e17=lit[17] e18=lit[18] e19=lit[19] e20=lit[20] e21=lit[21] e22=lit[22] e23=lit[23] e24=lit[24] e25=lit[25] e26=lit[26] e27=lit[27] e28=lit[28] e29=lit[29] e30=lit[30] e31=lit[31] e32=lit[32] e33=lit[33] e34=lit[34] e35=lit[35] e36=lit[36] e37=lit[37] e38=lit[38] e39=lit[39] e40=lit[40] e41=lit[41] e42=lit[42] e43=lit[43] e44=lit[44] e45=lit[45]
r_zb=zextb(l305) k1=eq(r_zb,l49) nk1=not(k1) if(nk1) ret(e1) end
r_zw=zextw(l70000) k2=eq(r_zw,l4464) nk2=not(k2) if(nk2) ret(e2) end
r_zd=zextd(l4294967305) k3=eq(r_zd,nine) nk3=not(k3) if(nk3) ret(e3) end
r_neg=sneg(five) r_abs=sabs(r_neg) k4=eq(r_abs,five) nk4=not(k4) if(nk4) ret(e4) end
k5=sgt(three,r_neg) nk5=not(k5) if(nk5) ret(e5) end
k6=sge(five,five) nk6=not(k6) if(nk6) ret(e6) end
v7=smin(r_neg,three) k7=eq(v7,r_neg) nk7=not(k7) if(nk7) ret(e7) end
v8=smax(r_neg,three) k8=eq(v8,three) nk8=not(k8) if(nk8) ret(e8) end
v9=umin(three,r_neg) k9=eq(v9,three) nk9=not(k9) if(nk9) ret(e9) end
v10=umax(three,r_neg) k10=eq(v10,r_neg) nk10=not(k10) if(nk10) ret(e10) end
v11=clz(one) k11=eq(v11,l63) nk11=not(k11) if(nk11) ret(e11) end
v12=clz(z) k12=eq(v12,l64) nk12=not(k12) if(nk12) ret(e12) end
v13=ctz(eight) k13=eq(v13,three) nk13=not(k13) if(nk13) ret(e13) end
v14=popcnt(l255) k14=eq(v14,eight) nk14=not(k14) if(nk14) ret(e14) end
v15=bswap(one) k15=eq(v15,lbs) nk15=not(k15) if(nk15) ret(e15) end
v16=rol(one,three) k16=eq(v16,eight) nk16=not(k16) if(nk16) ret(e16) end
v17=ror(eight,three) k17=eq(v17,one) nk17=not(k17) if(nk17) ret(e17) end
d2=itof(two) d3=itof(three) d5=itof(five)
d11=ffma(d2,d3,d5) v18=ftou(d11) k18=eq(v18,eleven) nk18=not(k18) if(nk18) ret(e18) end
dn5=fneg(d5) da5=fabs(dn5) k19=feq(da5,d5) nk19=not(k19) if(nk19) ret(e19) end
v20=fmin(d2,d5) k20=feq(v20,d2) nk20=not(k20) if(nk20) ret(e20) end
v21=fmax(d2,d5) k21=feq(v21,d5) nk21=not(k21) if(nk21) ret(e21) end
k22=fle(d5,d5) nk22=not(k22) if(nk22) ret(e22) end
v23=utof(three) k23=feq(v23,d3) nk23=not(k23) if(nk23) ret(e23) end
s2=itofs(two) s3=itofs(three) s5=itofs(five) s9=itofs(nine)
sa24=fsadd(s2,s3) v24=fstoi(sa24) k24=eq(v24,five) nk24=not(k24) if(nk24) ret(e24) end
sa25=fssub(s5,s2) v25=fstoi(sa25) k25=eq(v25,three) nk25=not(k25) if(nk25) ret(e25) end
smul=fsmul(s2,s3) v26=fstoi(smul) k26=eq(v26,six) nk26=not(k26) if(nk26) ret(e26) end
sa27=fsdiv(smul,s2) v27=fstoi(sa27) k27=eq(v27,three) nk27=not(k27) if(nk27) ret(e27) end
sa28=fssqrt(s9) v28=fstoi(sa28) k28=eq(v28,three) nk28=not(k28) if(nk28) ret(e28) end
sa29=fsfma(s2,s3,s5) v29=fstoi(sa29) k29=eq(v29,eleven) nk29=not(k29) if(nk29) ret(e29) end
k30=fslt(s2,s3) nk30=not(k30) if(nk30) ret(e30) end
k31=fsle(s3,s3) nk31=not(k31) if(nk31) ret(e31) end
sn5=fsneg(s5) sab5=fsabs(sn5) k32=fseq(sab5,s5) nk32=not(k32) if(nk32) ret(e32) end
hf=hasfma k33=eq(hf,one) nk33=not(k33) if(nk33) ret(e33) end
ba=mnew(l80) bb=mnew(l80) bd=mnew(l80)
msetlen(ba,l80) msetlen(bb,l80) msetlen(bd,l80)
i=cell(z)
loop ii=load(i) more=lt(ii,ten) brf(more)
  ip1=add(ii,one) fv=utof(ip1)
  msetfd(ba,ii,fv) msetfd(bb,ii,d2) msetfd(bd,ii,d3)
  store(i,ip1)
end
dotv=ydotpd(ba,bb,ten) v34=ftou(dotv) k34=eq(v34,l110) nk34=not(k34) if(nk34) ret(e34) end
yaxpypd(bd,d2,ba,ten) g35=mgetfd(bd,nine) v35=ftou(g35) k35=eq(v35,l23) nk35=not(k35) if(nk35) ret(e35) end
pa=mptr(ba) pb=mptr(bb) pd=mptr(bd)
yfmaddpd(pd,pa,pb) g36=mgetfd(bd,z) v36=ftou(g36) k36=eq(v36,seven) nk36=not(k36) if(nk36) ret(e36) end
hs=yhsumd(pb) v37=ftou(hs) k37=eq(v37,eight) nk37=not(k37) if(nk37) ret(e37) end
bx=mnew(l32) msetlen(bx,l32)
msetb(bx,z,l255)
g38=mgetb(bx,z) k38=eq(g38,l255) nk38=not(k38) if(nk38) ret(e38) end
g39=mgetbs(bx,z) n1=sneg(one) k39=eq(g39,n1) nk39=not(k39) if(nk39) ret(e39) end
msetw(bx,one,l65535)
g40=mgetw(bx,one) k40=eq(g40,l65535) nk40=not(k40) if(nk40) ret(e40) end
g41=mgetws(bx,one) k41=eq(g41,n1) nk41=not(k41) if(nk41) ret(e41) end
msetd(bx,one,l4294967295)
g42=mgetd(bx,one) k42=eq(g42,l4294967295) nk42=not(k42) if(nk42) ret(e42) end
g43=mgetds(bx,one) k43=eq(g43,n1) nk43=not(k43) if(nk43) ret(e43) end
g44=mgetq(bx,l999) k44=eq(g44,z) nk44=not(k44) if(nk44) ret(e44) end
by=mnew(l32) msetlen(by,l32)
mfill(by,l65,l16)
mcopy(bx,by,l16)
g45=mgetb(bx,l15) k45=eq(g45,l65) nk45=not(k45) if(nk45) ret(e45) end
l50=lit[50] l31=lit[31] e46=lit[46] e47=lit[47]
dvo=ydotpdo(ba,two,bb,two,five) v46=ftou(dvo) k46=eq(v46,l50) nk46=not(k46) if(nk46) ret(e46) end
yaxpypdo(bd,two,d2,ba,two,five) g47=mgetfd(bd,six) v47=ftou(g47) k47=eq(v47,l31) nk47=not(k47) if(nk47) ret(e47) end
mfree(ba) mfree(bb) mfree(bd) mfree(bx) mfree(by)
lit[0]
'@
    Set-Content "$dir/m2.rn" $m2Src -Encoding ascii

    # Run all positive programs under BOTH default and --opt
    foreach ($mode in @('default','opt')) {
        $fl = @('--allow-cap=ffi')
        if ($mode -eq 'opt') { $fl += '--opt' }
        Test-Run "$dir/union.rn" 0 $fl
        Test-Run "$dir/repr.rn" 0 $fl
        Test-Run "$dir/gfn.rn" 0 $fl
        Test-Run "$dir/nll.rn" 0 $fl
        Test-Run "$dir/reg_dyn.rn" 0 $fl
        Test-Run "$dir/m2.rn" 0 $fl
    }

    # Proof JSON checks
    $pn = Test-Proof "$dir/nll.rn"
    if (!$pn.nll) { throw "Expected nll:true in nll.rn proof JSON: $($pn | ConvertTo-Json -Compress)" }
    if ($pn.dynamic_bounds_guards -lt 2) { throw "Expected dynamic_bounds_guards>=2 in nll.rn: $($pn | ConvertTo-Json -Compress)" }

    $pd = Test-Proof "$dir/reg_dyn.rn"
    if (!$pd.nll -or $pd.dynamic_bounds_guards -lt 5) { throw "Expected nll:true and dynamic_bounds_guards>=5 in reg_dyn.rn: $($pd | ConvertTo-Json -Compress)" }

    # Negative refusal checks
    Test-Refusal $gfnBad 'E_TRAIT_BOUND' check
    Test-Refusal 'r4 named region[nll] mu:u z=lit[0] msetq(0,z,1) mgetq(0,z) m:u z=lit[0] mgetq(0,z) :u n=lit[8] v=lit[7] b=mnew(n) msetlen(b,n) m=bmut(b) a=call(1,b) c=call(0,m,v) mfree(b) sub(c,a)' 'E_REGION_BORROW' prove
    Test-Refusal 'r4 named region[nll] :u n=lit[8] b=mnew(n) msetlen(b,n) z=lit[0] mgetq(b,z)' 'E_REGION_LEAK' check
    Test-Refusal 'r4 named region[nll] m:u z=lit[0] mgetq(0,z) :u n=lit[8] b=mnew(n) msetlen(b,n) sh=bsh(b) mfree(b) a=call(0,sh) a' 'E_REGION_BORROW' prove

    Write-Host "PASS $($stats.native) native runs, $($stats.negative) rejections, $($stats.proof) proofs"
} finally {
    Pop-Location
}
