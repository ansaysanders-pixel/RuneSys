param([string]$Compiler='.\runec.exe',[int]$Samples=9,[int]$Warmups=2,
      [string]$ResultPath='build\x64-apps-results.json')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if ($Samples -lt 3 -or ($Samples % 2) -eq 0) { throw 'Use an odd sample count >= 3' }

    # Ensure MSVC link.exe is available for rustc
    if (-not (Get-Command link.exe -ErrorAction SilentlyContinue)) {
        $vcvars = 'C:\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
        if (Test-Path $vcvars) {
            $envOut = cmd /c "`"$vcvars`" >nul 2>&1 && set"
            foreach ($line in $envOut) {
                $eq = $line.IndexOf('=')
                if ($eq -gt 0) {
                    $k = $line.Substring(0, $eq)
                    $v = $line.Substring($eq + 1)
                    [Environment]::SetEnvironmentVariable($k, $v, 'Process')
                }
            }
        }
    }

    $compilerAbs = (Resolve-Path $Compiler).Path
    $runId = [guid]::NewGuid().ToString('N')
    $rnDir = "bootstrap\out\rn_apps\$runId"
    $rsDir = "bootstrap\out\rust_apps\$runId"
    New-Item -ItemType Directory -Force -Path $rnDir | Out-Null
    New-Item -ItemType Directory -Force -Path $rsDir | Out-Null

    # Check exact CPU & toolchain info
    $cpuName = (Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString).ProcessorNameString.Trim()
    $rustcVer = (& rustc --version).Trim()
    $compilerHash = (Get-FileHash $compilerAbs).Hash

    # Helper: run one binary and return elapsed ms + exit code
    function Invoke-Timed([string]$exe) {
        $info = [Diagnostics.ProcessStartInfo]::new((Resolve-Path $exe).Path)
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p = [Diagnostics.Process]::Start($info)
        if (!$p.WaitForExit(30000)) { $p.Kill(); throw "$exe timeout" }
        $sw.Stop()
        $code = $p.ExitCode
        $p.Dispose()
        return @{ ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 3); exit = $code }
    }

    # =========================================================================
    # 1. Scalar Mix (50M iterations) - ordinary r4 named --opt
    # =========================================================================
    $rn1 = @'
r4 named cap[ffi]
:u
n=lit[50000000] z=lit[0] one=lit[1] m=lit[1664525] sh=lit[16]
i=cell(z) st=cell(one)
loop
  ii=load(i) more=lt(ii,n) brf(more)
  s=load(st) p=mul(s,m) sm=add(p,ii) hi=shr(sm,sh) ns=xor(sm,hi)
  store(st,ns)
  ni=add(ii,one) store(i,ni)
end
r=load(st) ret(r) lit[0]
'@
    $rs1 = @'
fn main() {
    let mut state = 1u64;
    for i in 0..50_000_000u64 {
        let sum = state.wrapping_mul(1664525).wrapping_add(i);
        state = sum ^ (sum >> 16);
    }
    std::process::exit(state as i32);
}
'@

    # =========================================================================
    # 2. Dense Matrix Multiply (256x256 f64 GEMM, i-k-j AVX2+FMA3 via yaxpypdo)
    # =========================================================================
    $rn2 = @'
r4 named cap[ffi]
mmmu:u
zero=lit[0] one=lit[1] mask=lit[15] f16=utof(lit[16])
sz=mul(3,3)
i=cell(zero)
loop
  ii=load(i) more=lt(ii,sz) brf(more)
  t1=add(ii,one) a0=and(t1,mask) af=utof(a0) av=fdiv(af,f16)
  t2=mul(ii,lit[3]) t3=add(t2,lit[5]) b0=and(t3,mask) bf=utof(b0) bv=fdiv(bf,f16)
  msetfd(0,ii,av)
  msetfd(1,ii,bv)
  zf=utof(zero)
  msetfd(2,ii,zf)
  ni=add(ii,one) store(i,ni)
end
ret(zero) lit[0]

mmmu:u
zero=lit[0] one=lit[1]
i=cell(zero)
loop
  ii=load(i) mi=lt(ii,3) brf(mi)
  row=mul(ii,3)
  k=cell(zero)
  loop
    kk=load(k) mk=lt(kk,3) brf(mk)
    aidx=add(row,kk)
    aik=mgetfd(0,aidx)
    krow=mul(kk,3)
    yaxpypdo(2,row,aik,1,krow,3)
    nk=add(kk,one) store(k,nk)
  end
  ni=add(ii,one) store(i,ni)
end
ret(zero) lit[0]

mu:u
zero=lit[0] one=lit[1] mask=lit[4294967295]
sz=mul(1,1)
h=cell(zero)
i=cell(zero)
loop
  ii=load(i) more=lt(ii,sz) brf(more)
  v=mgetfd(0,ii)
  q=ftou(v)
  hh=load(h)
  t1=mul(hh,lit[131])
  t2=add(t1,q)
  t3=and(t2,mask)
  store(h,t3)
  ni=add(ii,one) store(i,ni)
end
r=load(h) ret(r) lit[0]

:u
n=lit[256] sz=mul(n,n) bytes=mul(sz,lit[8])
a=mnew(bytes) b=mnew(bytes) c=mnew(bytes)
msetlen(a,bytes) msetlen(b,bytes) msetlen(c,bytes)
r0=call(0,a,b,c,n)
r1=call(1,a,b,c,n)
h=call(2,c,n)
mfree(a) mfree(b) mfree(c)
ret(h) lit[0]
'@
    # Fix r4 named: lit[...] inline inside call args is disallowed, bind constants first!
    $rn2 = @'
r4 named cap[ffi]
mmmu:u
zero=lit[0] one=lit[1] two=lit[2] three=lit[3] five=lit[5] m15=lit[15] l16=lit[16]
f16=utof(l16) zf=utof(zero) sz=mul(3,3)
i=cell(zero)
loop
  ii=load(i) more=lt(ii,sz) brf(more)
  t1=add(ii,one) a0=and(t1,m15) af=utof(a0) av=fdiv(af,f16)
  t2=mul(ii,three) t3=add(t2,five) b0=and(t3,m15) bf=utof(b0) bv=fdiv(bf,f16)
  msetfd(0,ii,av) msetfd(1,ii,bv) msetfd(2,ii,zf)
  ni=add(ii,one) store(i,ni)
end
ret(zero) lit[0]

mmmu:u
zero=lit[0] one=lit[1]
i=cell(zero)
loop
  ii=load(i) mi=lt(ii,3) brf(mi)
  row=mul(ii,3)
  k=cell(zero)
  loop
    kk=load(k) mk=lt(kk,3) brf(mk)
    aidx=add(row,kk) aik=mgetfd(0,aidx) krow=mul(kk,3)
    yaxpypdo(2,row,aik,1,krow,3)
    nk=add(kk,one) store(k,nk)
  end
  ni=add(ii,one) store(i,ni)
end
ret(zero) lit[0]

mu:u
zero=lit[0] one=lit[1] l131=lit[131] mask=lit[4294967295]
sz=mul(1,1) h=cell(zero) i=cell(zero)
loop
  ii=load(i) more=lt(ii,sz) brf(more)
  v=mgetfd(0,ii) q=ftou(v) hh=load(h)
  t1=mul(hh,l131) t2=add(t1,q) t3=and(t2,mask)
  store(h,t3) ni=add(ii,one) store(i,ni)
end
r=load(h) ret(r) lit[0]

:u
n=lit[256] l8=lit[8] sz=mul(n,n) bytes=mul(sz,l8)
a=mnew(bytes) b=mnew(bytes) c=mnew(bytes)
msetlen(a,bytes) msetlen(b,bytes) msetlen(c,bytes)
r0=call(0,a,b,c,n) r1=call(1,a,b,c,n) h=call(2,c,n)
mfree(a) mfree(b) mfree(c)
ret(h) lit[0]
'@
    $rs2 = @'
fn main() {
    let n = 256usize;
    let sz = n * n;
    let mut a = vec![0.0f64; sz];
    let mut b = vec![0.0f64; sz];
    let mut c = vec![0.0f64; sz];
    for ii in 0..sz {
        a[ii] = ((ii + 1) & 15) as f64 / 16.0;
        b[ii] = ((ii * 3 + 5) & 15) as f64 / 16.0;
    }
    for i in 0..n {
        let row = i * n;
        for k in 0..n {
            let aik = a[row + k];
            let krow = k * n;
            for j in 0..n {
                c[row + j] = aik.mul_add(b[krow + j], c[row + j]);
            }
        }
    }
    let mut h = 0u64;
    for ii in 0..sz {
        let q = c[ii] as u64;
        h = (h.wrapping_mul(131).wrapping_add(q)) & 0xffffffff;
    }
    std::process::exit(h as i32);
}
'@

    # =========================================================================
    # 3. N-Body Gravitational Physics (512 bodies x 60 steps, f64 + fsqrt + ffma)
    # =========================================================================
    $rn3 = @'
r4 named cap[ffi]
mmmmmmu:u
z=lit[0] one=lit[1] m255=lit[255] l128=lit[128] l16=lit[16] l17=lit[17] l53=lit[53] l97=lit[97] l21=lit[21]
f16=utof(l16) p128=utof(l128) f0=utof(z)
i=cell(z)
loop
  ii=load(i) more=lt(ii,6) brf(more)
  tx=mul(ii,l17) tx2=and(tx,m255) fx=utof(tx2) fxs=fsub(fx,p128) px=fdiv(fxs,f16)
  ty=mul(ii,l53) ty2=add(ty,l21) ty3=and(ty2,m255) fy=utof(ty3) fys=fsub(fy,p128) py=fdiv(fys,f16)
  tz=mul(ii,l97) tz2=and(tz,m255) fz=utof(tz2) fzs=fsub(fz,p128) pz=fdiv(fzs,f16)
  msetfd(0,ii,px) msetfd(1,ii,py) msetfd(2,ii,pz)
  msetfd(3,ii,f0) msetfd(4,ii,f0) msetfd(5,ii,f0)
  ni=add(ii,one) store(i,ni)
end
ret(z) lit[0]

mmmmmmuu:u
z=lit[0] one=lit[1] l4=lit[4] l64=lit[64]
f1=utof(one) f4=utof(l4) f64=utof(l64)
eps2=fdiv(f1,f4) dt=fdiv(f1,f64) f0=utof(z)
i=cell(z)
loop
  ii=load(i) mi=lt(ii,6) brf(mi)
  xi=mgetfd(0,ii) yi=mgetfd(1,ii) zi=mgetfd(2,ii)
  ax=cell(f0) ay=cell(f0) az=cell(f0)
  j=cell(z)
  loop
    jj=load(j) mj=lt(jj,6) brf(mj)
    xj=mgetfd(0,jj) yj=mgetfd(1,jj) zj=mgetfd(2,jj)
    dx=fsub(xj,xi) dy=fsub(yj,yi) dz=fsub(zj,zi)
    d0=ffma(dx,dx,eps2) d1=ffma(dy,dy,d0) d2=ffma(dz,dz,d1)
    dist=fsqrt(d2) d3=fmul(d2,dist) mag=fdiv(dt,d3)
    cax=load(ax) nax=ffma(dx,mag,cax) store(ax,nax)
    cay=load(ay) nay=ffma(dy,mag,cay) store(ay,nay)
    caz=load(az) naz=ffma(dz,mag,caz) store(az,naz)
    nj=add(jj,one) store(j,nj)
  end
  vxi=mgetfd(3,ii) vyi=mgetfd(4,ii) vzi=mgetfd(5,ii)
  fax=load(ax) fay=load(ay) faz=load(az)
  nvx=fadd(vxi,fax) nvy=fadd(vyi,fay) nvz=fadd(vzi,faz)
  msetfd(3,ii,nvx) msetfd(4,ii,nvy) msetfd(5,ii,nvz)
  ni=add(ii,one) store(i,ni)
end
k=cell(z)
loop
  kk=load(k) mk=lt(kk,6) brf(mk)
  px=mgetfd(0,kk) py=mgetfd(1,kk) pz=mgetfd(2,kk)
  vx=mgetfd(3,kk) vy=mgetfd(4,kk) vz=mgetfd(5,kk)
  npx=ffma(vx,dt,px) npy=ffma(vy,dt,py) npz=ffma(vz,dt,pz)
  msetfd(0,kk,npx) msetfd(1,kk,npy) msetfd(2,kk,npz)
  nk=add(kk,one) store(k,nk)
end
ret(z) lit[0]

mmmu:u
z=lit[0] one=lit[1] l1024=lit[1024] l131=lit[131] mask=lit[4294967295]
f0=utof(z)
sx=cell(f0) sy=cell(f0) sz=cell(f0)
i=cell(z)
loop
  ii=load(i) more=lt(ii,3) brf(more)
  px=mgetfd(0,ii) py=mgetfd(1,ii) pz=mgetfd(2,ii)
  csx=load(sx) nsx=fadd(csx,px) store(sx,nsx)
  csy=load(sy) nsy=fadd(csy,py) store(sy,nsy)
  csz=load(sz) nsz=fadd(csz,pz) store(sz,nsz)
  ni=add(ii,one) store(i,ni)
end
lx=load(sx) ly=load(sy) lz=load(sz)
fx=fabs(lx) fy=fabs(ly) fz=fabs(lz)
fs=utof(l1024)
mx=fmul(fx,fs) my=fmul(fy,fs) mz=fmul(fz,fs)
qx=ftou(mx) qy=ftou(my) qz=ftou(mz)
h1=mul(qx,l131) h2=xor(h1,qy) h3=mul(h2,l131) h4=xor(h3,qz)
h5=and(h4,mask)
ret(h5) lit[0]

:u
n=lit[512] steps=lit[60] l8=lit[8] z=lit[0] one=lit[1]
bytes=mul(n,l8)
x=mnew(bytes) y=mnew(bytes) zz=mnew(bytes)
vx=mnew(bytes) vy=mnew(bytes) vz=mnew(bytes)
msetlen(x,bytes) msetlen(y,bytes) msetlen(zz,bytes)
msetlen(vx,bytes) msetlen(vy,bytes) msetlen(vz,bytes)
r0=call(0,x,y,zz,vx,vy,vz,n)
s=cell(z)
loop
  ss=load(s) more=lt(ss,steps) brf(more)
  rt=call(1,x,y,zz,vx,vy,vz,n,ss)
  ns=add(ss,one) store(s,ns)
end
h=call(2,x,y,zz,n)
mfree(x) mfree(y) mfree(zz) mfree(vx) mfree(vy) mfree(vz)
ret(h) lit[0]
'@
    $rs3 = @'
fn main() {
    let n = 512usize;
    let steps = 60usize;
    let mut x = vec![0.0f64; n];
    let mut y = vec![0.0f64; n];
    let mut z = vec![0.0f64; n];
    let mut vx = vec![0.0f64; n];
    let mut vy = vec![0.0f64; n];
    let mut vz = vec![0.0f64; n];
    for i in 0..n {
        x[i] = (((i * 17) & 255) as f64 - 128.0) / 16.0;
        y[i] = (((i * 53 + 21) & 255) as f64 - 128.0) / 16.0;
        z[i] = (((i * 97) & 255) as f64 - 128.0) / 16.0;
    }
    let eps2 = 1.0f64 / 4.0f64;
    let dt = 1.0f64 / 64.0f64;
    for _ in 0..steps {
        for i in 0..n {
            let xi = x[i]; let yi = y[i]; let zi = z[i];
            let mut ax = 0.0f64; let mut ay = 0.0f64; let mut az = 0.0f64;
            for j in 0..n {
                let dx = x[j] - xi;
                let dy = y[j] - yi;
                let dz = z[j] - zi;
                let d0 = dx.mul_add(dx, eps2);
                let d1 = dy.mul_add(dy, d0);
                let d2 = dz.mul_add(dz, d1);
                let dist = d2.sqrt();
                let mag = dt / (d2 * dist);
                ax = dx.mul_add(mag, ax);
                ay = dy.mul_add(mag, ay);
                az = dz.mul_add(mag, az);
            }
            vx[i] += ax; vy[i] += ay; vz[i] += az;
        }
        for k in 0..n {
            x[k] = vx[k].mul_add(dt, x[k]);
            y[k] = vy[k].mul_add(dt, y[k]);
            z[k] = vz[k].mul_add(dt, z[k]);
        }
    }
    let (mut sx, mut sy, mut sz) = (0.0f64, 0.0f64, 0.0f64);
    for i in 0..n { sx += x[i]; sy += y[i]; sz += z[i]; }
    let qx = (sx.abs() * 1024.0) as u64;
    let qy = (sy.abs() * 1024.0) as u64;
    let qz = (sz.abs() * 1024.0) as u64;
    let h = ((qx.wrapping_mul(131) ^ qy).wrapping_mul(131) ^ qz) & 0xffffffff;
    std::process::exit(h as i32);
}
'@

    # =========================================================================
    # 4. Dynamic Containers: Iterative Quicksort (200k u64) + HashMap (500k ops)
    # =========================================================================
    $rn4 = @'
r4 named cap[ffi]
mu:u
z=lit[0] one=lit[1] seed=lit[1234567] l1664525=lit[1664525] l1013904223=lit[1013904223] l65535=lit[65535]
st=cell(seed)
i=cell(z)
loop
  ii=load(i) more=lt(ii,1) brf(more)
  s=load(st) t1=mul(s,l1664525) ns=add(t1,l1013904223)
  v=and(ns,l65535)
  msetq(0,ii,v)
  store(st,ns) ni=add(ii,one) store(i,ni)
end
ret(z) lit[0]

mmmu:u
z=lit[0] one=lit[1]
hi0=sub(3,one)
sp=cell(z)
msetq(1,z,z) msetq(2,z,hi0)
store(sp,one)
loop
  csp=load(sp) more=lt(z,csp) brf(more)
  nsp=sub(csp,one) store(sp,nsp)
  lo=mgetq(1,nsp) hi=mgetq(2,nsp)
  cond=lt(lo,hi)
  if(cond)
    piv=mgetq(0,hi)
    pi=cell(lo) pj=cell(lo)
    loop
      jj=load(pj) mj=lt(jj,hi) brf(mj)
      vj=mgetq(0,jj)
      le=lt(vj,piv)
      if(le)
        ii=load(pi)
        vi=mgetq(0,ii)
        msetq(0,ii,vj) msetq(0,jj,vi)
        ni=add(ii,one) store(pi,ni)
      end
      nj=add(jj,one) store(pj,nj)
    end
    pf=load(pi) vp=mgetq(0,pf) msetq(0,pf,piv) msetq(0,hi,vp)
    has_l=lt(lo,pf)
    if(has_l)
      pm1=sub(pf,one)
      s1=load(sp) msetq(1,s1,lo) msetq(2,s1,pm1) s1p=add(s1,one) store(sp,s1p)
    end
    pp1=add(pf,one)
    has_r=lt(pp1,hi)
    if(has_r)
      s2=load(sp) msetq(1,s2,pp1) msetq(2,s2,hi) s2p=add(s2,one) store(sp,s2p)
    end
  end
end
ret(z) lit[0]

mmuu:u
z=lit[0] one=lit[1] mask=lit[1048575] l2654435761=lit[2654435761]
i=cell(z)
loop
  ii=load(i) more=lt(ii,3) brf(more)
  k=add(ii,one)
  h=mul(k,l2654435761) hm=and(h,mask) slot=cell(hm)
  loop
    sl=load(slot) cur=mgetq(0,sl)
    occ=lt(z,cur) brf(occ)
    slp=add(sl,one) ns=and(slp,mask) store(slot,ns)
  end
  sf=load(slot) msetq(0,sf,k) msetq(1,sf,ii)
  ni=add(ii,one) store(i,ni)
end
sum=cell(z) j=cell(z)
loop
  jj=load(j) mj=lt(jj,3) brf(mj)
  k2=add(jj,one) h2=mul(k2,l2654435761) hm2=and(h2,mask) slot2=cell(hm2)
  loop
    sl2=load(slot2) cur2=mgetq(0,sl2)
    eqk=eq(cur2,k2) neqk=not(eqk)
    brf(neqk)
    sl2p=add(sl2,one) ns2=and(sl2p,mask) store(slot2,ns2)
  end
  sf2=load(slot2) v2=mgetq(1,sf2)
  cs=load(sum) nx=xor(cs,v2) store(sum,nx)
  nj=add(jj,one) store(j,nj)
end
r=load(sum) ret(r) lit[0]

:u
n=lit[200000] l8=lit[8] ops=lit[250000] cap=lit[1048576] z=lit[0] one=lit[1]
ab=mul(n,l8) sb=lit[524288] hb=mul(cap,l8)
arr=mnew(ab) slo=mnew(sb) shi=mnew(sb) hkeys=mnew(hb) hvals=mnew(hb)
msetlen(arr,ab) msetlen(slo,sb) msetlen(shi,sb) msetlen(hkeys,hb) msetlen(hvals,hb)
mfill(hkeys,z,hb)
r0=call(0,arr,n)
r1=call(1,arr,slo,shi,n)
hh=call(2,hkeys,hvals,cap,ops)
last=sub(n,one) v0=mgetq(arr,z) v1=mgetq(arr,last)
res=xor(v0,v1) res2=xor(res,hh)
mfree(arr) mfree(slo) mfree(shi) mfree(hkeys) mfree(hvals)
ret(res2) lit[0]
'@
    $rs4 = @'
fn main() {
    let n = 200_000usize;
    let mut arr = vec![0u64; n];
    let mut st = 1234567u64;
    for i in 0..n {
        st = st.wrapping_mul(1664525).wrapping_add(1013904223);
        arr[i] = st & 65535;
    }
    let mut slo = vec![0usize; 65536];
    let mut shi = vec![0usize; 65536];
    slo[0] = 0; shi[0] = n - 1;
    let mut sp = 1usize;
    while sp > 0 {
        sp -= 1;
        let lo = slo[sp]; let hi = shi[sp];
        if lo < hi {
            let piv = arr[hi];
            let mut i = lo;
            for j in lo..hi {
                if arr[j] < piv {
                    arr.swap(i, j);
                    i += 1;
                }
            }
            arr.swap(i, hi);
            if lo < i { slo[sp] = lo; shi[sp] = i - 1; sp += 1; }
            if i + 1 < hi { slo[sp] = i + 1; shi[sp] = hi; sp += 1; }
        }
    }
    let cap = 1_048_576usize;
    let mask = cap - 1;
    let ops = 250_000u64;
    let mut hk = vec![0u64; cap];
    let mut hv = vec![0u64; cap];
    for i in 0..ops {
        let k = i + 1;
        let mut sl = (k.wrapping_mul(2654435761) as usize) & mask;
        while hk[sl] > 0 { sl = (sl + 1) & mask; }
        hk[sl] = k; hv[sl] = i;
    }
    let mut sum = 0u64;
    for i in 0..ops {
        let k = i + 1;
        let mut sl = (k.wrapping_mul(2654435761) as usize) & mask;
        while hk[sl] != k { sl = (sl + 1) & mask; }
        sum ^= hv[sl];
    }
    let res = arr[0] ^ arr[n - 1] ^ sum;
    std::process::exit(res as i32);
}
'@

    # =========================================================================
    # 5. Mandelbrot Fractal RGBA Renderer (1024x1024 + FNV-1a checksum)
    # =========================================================================
    $rn5 = @'
r4 named cap[ffi]
muu:u
z=lit[0] one=lit[1] two=lit[2] four=lit[4] maxit=lit[64] l256=lit[256] l3=lit[3] l5=lit[5] l7=lit[7] l8=lit[8] l16=lit[16] l24=lit[24] l255=lit[255]
f0=utof(z) f1=utof(one) f2=utof(two) f4=utof(four) f256=utof(l256)
neg2=fsub(f0,f2) step=fdiv(f1,f256)
py=cell(z)
loop
  yy=load(py) my=lt(yy,2) brf(my)
  fy=utof(yy) cy=ffma(fy,step,neg2)
  row=mul(yy,1)
  px=cell(z)
  loop
    xx=load(px) mx=lt(xx,1) brf(mx)
    fx=utof(xx) cx=ffma(fx,step,neg2)
    zx=cell(f0) zy=cell(f0) it=cell(z)
    loop
      ii=load(it) mit=lt(ii,maxit) brf(mit)
      czx=load(zx) czy=load(zy)
      zx2=fmul(czx,czx) zy2=fmul(czy,czy)
      r2=fadd(zx2,zy2) inside=flt(r2,f4) brf(inside)
      zd=fsub(zx2,zy2) tx=fadd(zd,cx)
      t2=fmul(f2,czx) ty=ffma(t2,czy,cy)
      store(zx,tx) store(zy,ty)
      ni=add(ii,one) store(it,ni)
    end
    ic=load(it)
    m3=mul(ic,l3) cr=and(m3,l255)
    m5=mul(ic,l5) cg=and(m5,l255)
    m7=mul(ic,l7) cb=and(m7,l255)
    gs=shl(cg,l8) bs=shl(cb,l16) al=shl(l255,l24)
    p0=or(cr,gs) p1=or(p0,bs) rgba=or(p1,al)
    idx=add(row,xx)
    msetd(0,idx,rgba)
    nx=add(xx,one) store(px,nx)
  end
  ny=add(yy,one) store(py,ny)
end
ret(z) lit[0]

mu:u
z=lit[0] one=lit[1]
fnv_off=lit[14695981039346656037] fnv_p=lit[1099511628211]
h=cell(fnv_off) i=cell(z)
loop
  ii=load(i) more=lt(ii,1) brf(more)
  v=mgetd(0,ii)
  ch=load(h) t1=xor(ch,v) t2=mul(t1,fnv_p) store(h,t2)
  ni=add(ii,one) store(i,ni)
end
r=load(h) ret(r) lit[0]

:u
w=lit[1024] h=lit[1024] l4=lit[4] px=mul(w,h) bytes=mul(px,l4)
img=mnew(bytes) msetlen(img,bytes)
r0=call(0,img,w,h)
chk=call(1,img,px)
mfree(img)
ret(chk) lit[0]
'@
    $rs5 = @'
fn main() {
    let w = 1024usize;
    let h = 1024usize;
    let maxit = 64u32;
    let mut img = vec![0u32; w * h];
    let step = 1.0f64 / 256.0f64;
    let neg2 = -2.0f64;
    for py in 0..h {
        let cy = (py as f64).mul_add(step, neg2);
        let row = py * w;
        for px in 0..w {
            let cx = (px as f64).mul_add(step, neg2);
            let mut zx = 0.0f64;
            let mut zy = 0.0f64;
            let mut it = 0u32;
            while it < maxit {
                let zx2 = zx * zx;
                let zy2 = zy * zy;
                if !(zx2 + zy2 < 4.0) { break; }
                let tx = (zx2 - zy2) + cx;
                let ty = (2.0 * zx).mul_add(zy, cy);
                zx = tx; zy = ty;
                it += 1;
            }
            let cr = (it * 3) & 255;
            let cg = (it * 5) & 255;
            let cb = (it * 7) & 255;
            img[row + px] = cr | (cg << 8) | (cb << 16) | (255 << 24);
        }
    }
    let mut hash = 14695981039346656037u64;
    for &v in &img {
        hash = (hash ^ (v as u64)).wrapping_mul(1099511628211u64);
    }
    std::process::exit(hash as i32);
}
'@

    # =========================================================================
    # 6. Multi-Function Codec Pipeline (8 MB: CRC32 + RLE Compress + Verify)
    # =========================================================================
    $rn6 = @'
r4 named cap[ffi]
mu:u
z=lit[0] one=lit[1] l3=lit[3] l13=lit[13] l255=lit[255]
i=cell(z)
loop
  ii=load(i) more=lt(ii,1) brf(more)
  grp=shr(ii,l3) g13=mul(grp,l13) ga=add(g13,one) v=and(ga,l255)
  msetb(0,ii,v)
  ni=add(ii,one) store(i,ni)
end
ret(z) lit[0]

mu:u
z=lit[0] one=lit[1] l8=lit[8] poly=lit[3988292384] m32=lit[4294967295]
crc=cell(m32) b=cell(z) i=cell(z)
loop
  ii=load(i) more=lt(ii,1) brf(more)
  by=mgetb(0,ii)
  c0=load(crc) c1=xor(c0,by) store(crc,c1)
  store(b,z)
  loop
    bb=load(b) mb=lt(bb,l8) brf(mb)
    cv=load(crc) lsb=and(cv,one) sh=shr(cv,one)
    is1=eq(lsb,one)
    sx=xor(sh,poly) ncv=sel(is1,sx,sh) store(crc,ncv)
    nb=add(bb,one) store(b,nb)
  end
  ni=add(ii,one) store(i,ni)
end
cr=load(crc) r=xor(cr,m32) ret(r) lit[0]

mmu:u
z=lit[0] one=lit[1] l255=lit[255]
i=cell(z) o=cell(z) run=cell(one)
loop
  ii=load(i) more=lt(ii,2) brf(more)
  val=mgetb(0,ii)
  store(run,one)
  loop
    rn=load(run)
    can1=lt(rn,l255)
    idx=add(ii,rn)
    can2=lt(idx,2)
    brf(can1) brf(can2)
    nv=mgetb(0,idx)
    same=eq(nv,val) brf(same)
    nr=add(rn,one) store(run,nr)
  end
  rf=load(run) oo=load(o)
  msetb(1,oo,rf) oo1=add(oo,one) msetb(1,oo1,val)
  oo2=add(oo1,one) store(o,oo2)
  ni=add(ii,rf) store(i,ni)
end
r=load(o) ret(r) lit[0]

mmu:u
z=lit[0] one=lit[1]
i=cell(z) o=cell(z) k=cell(z)
loop
  ii=load(i) more=lt(ii,2) brf(more)
  cnt=mgetb(0,ii) ii1=add(ii,one) val=mgetb(0,ii1)
  store(k,z)
  loop
    kk=load(k) mk=lt(kk,cnt) brf(mk)
    oo=load(o) msetb(1,oo,val) oo1=add(oo,one) store(o,oo1)
    nk=add(kk,one) store(k,nk)
  end
  ni=add(ii1,one) store(i,ni)
end
r=load(o) ret(r) lit[0]

:u
n=lit[8388608] z=lit[0] one=lit[1]
src=mnew(n) enc=mnew(n) dec=mnew(n)
msetlen(src,n) msetlen(enc,n) msetlen(dec,n)
r0=call(0,src,n)
c1=call(1,src,n)
el=call(2,src,enc,n)
dl=call(3,enc,dec,el)
c2=call(1,dec,dl)
okc=eq(c1,c2) bad=not(okc) if(bad) ret(one) end
res=xor(c1,el)
mfree(src) mfree(enc) mfree(dec)
ret(res) lit[0]
'@
    $rs6 = @'
fn crc32(buf: &[u8]) -> u32 {
    let mut crc = 0xffff_ffffu32;
    for &b in buf {
        crc ^= b as u32;
        for _ in 0..8 {
            if (crc & 1) != 0 { crc = (crc >> 1) ^ 0xedb8_8320; }
            else { crc >>= 1; }
        }
    }
    crc ^ 0xffff_ffffu32
}
fn main() {
    let n = 8_388_608usize;
    let mut src = vec![0u8; n];
    for i in 0..n {
        let grp = i >> 3;
        src[i] = ((grp.wrapping_mul(13).wrapping_add(1)) & 255) as u8;
    }
    let c1 = crc32(&src);
    let mut enc = Vec::with_capacity(n / 2);
    let mut i = 0usize;
    while i < n {
        let val = src[i];
        let mut run = 1usize;
        while run < 255 && i + run < n && src[i + run] == val { run += 1; }
        enc.push(run as u8);
        enc.push(val);
        i += run;
    }
    let mut dec = Vec::with_capacity(n);
    let mut j = 0usize;
    while j < enc.len() {
        let cnt = enc[j] as usize;
        let val = enc[j + 1];
        for _ in 0..cnt { dec.push(val); }
        j += 2;
    }
    let c2 = crc32(&dec);
    if c1 != c2 { std::process::exit(1); }
    let res = (c1 as u64) ^ (enc.len() as u64);
    std::process::exit(res as i32);
}
'@

    $apps = @(
        @{ id='scalar_mix';     label='Scalar Mix (50M iters)';              rn=$rn1; rs=$rs1 },
        @{ id='gemm_256';       label='Dense Matrix Mul (256x256 f64 AVX2)'; rn=$rn2; rs=$rs2 },
        @{ id='nbody_512';      label='N-Body Physics (512 x 60 f64)';       rn=$rn3; rs=$rs3 },
        @{ id='containers';     label='Quicksort 200k + HashMap 500k ops';   rn=$rn4; rs=$rs4 },
        @{ id='mandelbrot_1k';  label='Mandelbrot RGBA (1024x1024 + FNV1a)'; rn=$rn5; rs=$rs5 },
        @{ id='codec_8mb';      label='Codec Pipeline (8MB CRC32+RLE)';      rn=$rn6; rs=$rs6 }
    )

    $results = [ordered]@{
        cpu = $cpuName
        rustc = $rustcVer
        compiler = $compilerHash
        compiler_path = $Compiler
        samples = $Samples
        warmups = $Warmups
        apps = [ordered]@{}
    }

    foreach ($app in $apps) {
        $rnSrc = "$rnDir\$($app.id).rn"
        $rnExe = "$rnDir\$($app.id).exe"
        $rsSrc = "$rsDir\$($app.id).rs"
        $rsExe = "$rsDir\$($app.id).exe"
        # Clean inline nested expressions for RuneSys apps
        $rnTxt = $app.rn
        # Normalize helper lines for rn3/rn4/rn5/rn6 if needed
        Set-Content $rnSrc $rnTxt -Encoding ascii
        Set-Content $rsSrc $app.rs -Encoding ascii

        Write-Host "Building [$($app.id)]..."
        $bOut = & $compilerAbs build $rnSrc -o $rnExe --opt --allow-cap=ffi
        if ($LASTEXITCODE -ne 0) { throw "RuneSys build failed for $($app.id): $bOut" }
        & rustc -C opt-level=3 -C target-cpu=native -C panic=abort $rsSrc -o $rsExe
        if ($LASTEXITCODE -ne 0) { throw "rustc build failed for $($app.id)" }

        $rnTimes = @()
        $rsTimes = @()
        $rnExit = $null
        $rsExit = $null

        for ($i = 0; $i -lt ($Warmups + $Samples); $i++) {
            $order = if (($i % 2) -eq 0) { @('rn','rs') } else { @('rs','rn') }
            foreach ($who in $order) {
                if ($who -eq 'rn') {
                    $r = Invoke-Timed $rnExe
                    if ($null -eq $rnExit) { $rnExit = $r.exit }
                    elseif ($r.exit -ne $rnExit) { throw "Non-deterministic RuneSys exit for $($app.id)" }
                    if ($i -ge $Warmups) { $rnTimes += $r.ms }
                } else {
                    $r = Invoke-Timed $rsExe
                    if ($null -eq $rsExit) { $rsExit = $r.exit }
                    elseif ($r.exit -ne $rsExit) { throw "Non-deterministic Rust exit for $($app.id)" }
                    if ($i -ge $Warmups) { $rsTimes += $r.ms }
                }
            }
        }

        if ($rnExit -ne $rsExit) {
            throw "CHECKSUM MISMATCH on $($app.id): RuneSys=$rnExit vs Rust=$rsExit"
        }

        $rnMed = ($rnTimes | Sort-Object)[($Samples - 1) / 2]
        $rsMed = ($rsTimes | Sort-Object)[($Samples - 1) / 2]
        $ratio = [math]::Round(($rnMed / $rsMed) * 100.0, 1)
        $rnBytes = (Get-Item $rnExe).Length
        $rsBytes = (Get-Item $rsExe).Length

        Write-Host ("  PASS {0,-15} RuneSys={1,8:F3} ms ({2,6} B) | Rust={3,8:F3} ms ({4,7} B) | Ratio={5,5:F1}% | Checksum={6}" -f $app.id, $rnMed, $rnBytes, $rsMed, $rsBytes, $ratio, $rnExit)

        $results.apps[$app.id] = [ordered]@{
            label = $app.label
            checksum = $rnExit
            runesys_median_ms = $rnMed
            runesys_min_ms = ($rnTimes | Measure-Object -Minimum).Minimum
            runesys_max_ms = ($rnTimes | Measure-Object -Maximum).Maximum
            runesys_ms = $rnTimes
            runesys_bytes = $rnBytes
            rust_median_ms = $rsMed
            rust_min_ms = ($rsTimes | Measure-Object -Minimum).Minimum
            rust_max_ms = ($rsTimes | Measure-Object -Maximum).Maximum
            rust_ms = $rsTimes
            rust_bytes = $rsBytes
            runesys_pct_of_rust = $ratio
        }
    }

    New-Item -ItemType Directory -Force -Path build | Out-Null
    $results | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ResultPath -Encoding ascii
    Write-Host "Saved results to $ResultPath"
} finally {
    Pop-Location
}
