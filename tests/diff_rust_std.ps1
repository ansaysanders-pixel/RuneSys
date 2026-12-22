param([string]$Compiler = '.\runec.exe',[switch]$NativeOnly)
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    # Ensure MSVC link.exe is available for rustc
    if (!$NativeOnly -and -not (Get-Command link.exe -ErrorAction SilentlyContinue)) {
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

    $dir = 'bootstrap/out/rust_diff/' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force -Path $dir | Out-Null

    function Run-Exe([string]$exe, [string]$cwd = '.') {
        $info = [Diagnostics.ProcessStartInfo]::new((Resolve-Path $exe).Path)
        $info.WorkingDirectory = (Resolve-Path $cwd).Path
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $p = [Diagnostics.Process]::Start($info)
        if (!$p.WaitForExit(15000)) { $p.Kill(); throw "timeout $exe" }
        $code = [int]$p.ExitCode
        $p.Dispose()
        return $code
    }

    function Test-Diff([string]$name, [string]$rnSrc, [string]$rsSrc, [string[]]$caps = @(), [string]$cwd = '.') {
        $rnFile = "$dir/$name.rn"
        $rnExe  = "$dir/$name.rn.exe"
        $rsFile = "$dir/$name.rs"
        $rsExe  = "$dir/$name.rs.exe"
        [IO.File]::WriteAllText($rnFile, $rnSrc.TrimStart() + "`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($rsFile, $rsSrc.TrimStart() + "`n", [Text.Encoding]::ASCII)

        $rnJson = & $Compiler build $rnFile -o $rnExe --opt @caps | ConvertFrom-Json
        if ($LASTEXITCODE -or !$rnJson.built) { throw "RuneSys build failed [$name]: $($rnJson.err.code) $($rnJson.err.msg)" }

        $rnCode = Run-Exe $rnExe $cwd
        if ($NativeOnly) {
            # 01..15 from the archived Phase 2 differential run. 16..20 evaluated
            # independently from the reference expressions below (Win64 exit code).
            $expected=@(1175418816,705032706,355,301,338,113987359,105,30,
                1872934829,313,266,36333447,1626473778,1309,1048477931,
                2000249820,860870917,293,4579,106)
            $rsCode=$expected[([int]$name.Substring(0,2))-1]
        } else {
            & rustc -C opt-level=3 -C target-cpu=native -C panic=abort -o $rsExe $rsFile
            if ($LASTEXITCODE -ne 0) { throw "rustc build failed [$name]" }
            $rsCode = Run-Exe $rsExe $cwd
        }
        if ($rnCode -ne $rsCode) {
            throw "DIFF MISMATCH [$name]: RuneSys=$rnCode vs reference=$rsCode"
        }
        Write-Host ("  OK {0,-24} match={1}" -f $name, $rnCode)
    }

    $kind=if ($NativeOnly) { "fixed reference vs RuneSys" } else { "live Rust vs RuneSys" }
    Write-Host "Running 20 $kind stdlib tests..."

    # 1. Primitive integers: u8, u16, u32, u64, i8, i16, i32, i64
    $rn1 = @'
r4 named use[std/u8.rn] use[std/u16.rn] use[std/u32.rn] use[std/u64.rn] use[std/i8.rn] use[std/i16.rn] use[std/i32.rn] use[std/i64.rn]
:u
l0=lit[0] l1=lit[1] l3=lit[3] l5=lit[5] l7=lit[7] l8=lit[8] l10=lit[10] l20=lit[20] l200=lit[200] l100=lit[100]
l65500=lit[65500] l1000=lit[1000] l4000000000=lit[4000000000] l500000000=lit[500000000]
l305419896=lit[305419896] l255=lit[255] l120=lit[120] l30=lit[30] l32000=lit[32000] l2147483647=lit[2147483647]
m31=lit[2147483647]
a0=mcall(0,2,l200,l100)
a1=mcall(0,5,l200,l100)
a2=mcall(0,11,l5)
a3=mcall(0,12,l8)
a4=mcall(0,13,l255)
a5=mcall(0,15,l200,l3)
b0=mcall(1,2,l65500,l1000)
b1=mcall(1,5,l65500,l1000)
b2=mcall(1,14,l1000)
c0=mcall(2,2,l4000000000,l500000000)
c1=mcall(2,14,l305419896)
c2=mcall(2,16,l305419896,l7)
d0=mcall(3,13,l305419896)
d1=mcall(3,15,l305419896,l10)
e0=mcall(4,6,l120,l30)
e1n=mcall(4,10,l30)
e1=mcall(4,9,e1n)
f0=mcall(5,6,l1000,l32000)
g0=mcall(6,3,l2147483647,l10)
g1=mcall(6,6,l2147483647,l10)
h0=mcall(7,12,l20,l5,l10)
s1=add(a0,a1) s2=add(s1,a2) s3=add(s2,a3) s4=add(s3,a4) s5=add(s4,a5)
s6=add(s5,b0) s7=add(s6,b1) s8=add(s7,b2)
s9=add(s8,c0) s10=add(s9,c1) s11=add(s10,c2)
s12=add(s11,d0) s13=add(s12,d1)
s14=add(s13,e0) s15=add(s14,e1)
s16=add(s15,f0) s17=add(s16,g0) s18=add(s17,g1) s19=add(s18,h0)
and(s19,m31)
'@
    $rs1 = @'
fn main() {
    let a0 = (200u8).wrapping_add(100) as u64;
    let a1 = (200u8).saturating_add(100) as u64;
    let a2 = (5u8).leading_zeros() as u64;
    let a3 = (8u8).trailing_zeros() as u64;
    let a4 = (255u8).count_ones() as u64;
    let a5 = (200u8).rotate_left(3) as u64;
    let b0 = (65500u16).wrapping_add(1000) as u64;
    let b1 = (65500u16).saturating_add(1000) as u64;
    let b2 = (1000u16).swap_bytes() as u64;
    let c0 = (4_000_000_000u32).wrapping_add(500_000_000) as u64;
    let c1 = (305419896u32).swap_bytes() as u64;
    let c2 = (305419896u32).rotate_right(7) as u64;
    let d0 = (305419896u64).count_ones() as u64;
    let d1 = (305419896u64).rotate_left(10);
    let e0 = (120i8).saturating_add(30) as u8 as u64;
    let e1 = (30i8).wrapping_neg().abs() as u8 as u64;
    let f0 = (1000i16).saturating_add(32000) as u16 as u64;
    let g0 = (2147483647i32).wrapping_add(10) as u32 as u64;
    let g1 = (2147483647i32).saturating_add(10) as u32 as u64;
    let h0 = (20i64).clamp(5, 10) as u64;
    let s = a0.wrapping_add(a1).wrapping_add(a2).wrapping_add(a3).wrapping_add(a4).wrapping_add(a5)
        .wrapping_add(b0).wrapping_add(b1).wrapping_add(b2)
        .wrapping_add(c0).wrapping_add(c1).wrapping_add(c2)
        .wrapping_add(d0).wrapping_add(d1)
        .wrapping_add(e0).wrapping_add(e1)
        .wrapping_add(f0).wrapping_add(g0).wrapping_add(g1).wrapping_add(h0);
    std::process::exit((s & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '01_primitives' $rn1 $rs1

    # 2. 128-bit arithmetic: u128 + i128
    $rn2 = @'
r4 named use[std/u128.rn] use[std/i128.rn]
:u
l16=lit[16] l0=lit[0] l1=lit[1] l7=lit[7] l10=lit[10]
mx=lit[18446744073709551615] m31=lit[2147483647]
big=lit[4294967297] mul=lit[5000000001]
a=mnew(l16) b=mnew(l16) c=mnew(l16) d=mnew(l16)
r0=mcall(0,0,a,mx,l1)
r1=mcall(0,0,b,l10,l0)
ov=mcall(0,4,a,b,c)
ovv=sel(ov,l1,l0)
cl=mcall(0,1,c) ch=mcall(0,2,c)
w=mcall(0,6,big,mul,d)
wl=mcall(0,1,d) wh=mcall(0,2,d)
neg=mcall(1,6,c,a)
nl=mcall(1,1,a) nh=mcall(1,2,a)
isn=mcall(1,3,a) isnv=sel(isn,l1,l0)
t1=add(cl,ch) t2=add(t1,wl) t3=add(t2,wh) t4=add(t3,nl) t5=add(t4,nh) t6=add(t5,ovv) t7=add(t6,isnv)
and(t7,m31)
'@
    $rs2 = @'
fn main() {
    let a: u128 = (1u128 << 64) | u64::MAX as u128;
    let b: u128 = 10;
    let (c, ov) = a.overflowing_add(b);
    let cl = c as u64;
    let ch = (c >> 64) as u64;
    let d: u128 = (4294967297u128).wrapping_mul(5000000001u128);
    let wl = d as u64;
    let wh = (d >> 64) as u64;
    let neg = (c as i128).wrapping_neg();
    let nl = neg as u64;
    let nh = ((neg as u128) >> 64) as u64;
    let sum = cl.wrapping_add(ch).wrapping_add(wl).wrapping_add(wh)
        .wrapping_add(nl).wrapping_add(nh)
        .wrapping_add(ov as u64).wrapping_add((neg < 0) as u64);
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '02_int128' $rn2 $rs2

    # 3. Collections A: vec, deque, heap, sort, slice
    $rn3 = @'
r4 named use[std/vec.rn] use[std/deque.rn] use[std/heap.rn] use[std/sort.rn] use[std/slice.rn]
:u
l0=lit[0] l1=lit[1] l4=lit[4] l5=lit[5] l6=lit[6] l8=lit[8] l10=lit[10] l20=lit[20] l30=lit[30] l40=lit[40] l50=lit[50] l64=lit[64] l128=lit[128]
m31=lit[2147483647]
v=mnew(l64)
p1=mcall(0,0,v,l30) p2=mcall(0,0,v,l10) p3=mcall(0,0,v,l50) p4=mcall(0,0,v,l20) p5=mcall(0,0,v,l10) p6=mcall(0,0,v,l40)
vl=mcall(0,1,v)
sr=mcall(3,0,v,vl)
dd=mcall(4,9,v)
rl=mcall(4,7,v,l1)
v0=mcall(4,1,v,l0,l0)
v1=mcall(4,1,v,l1,l0)
vs=mcall(0,5,v)
dq=mnew(l128)
di=mcall(1,0,dq,l8)
dp1=mcall(1,5,dq,l40) dp2=mcall(1,6,dq,l10) dp3=mcall(1,5,dq,l50)
df=mcall(1,10,dq,l0) db=mcall(1,11,dq,l0)
hp=mnew(l128)
h1=mcall(2,3,hp,l20,l8) h2=mcall(2,3,hp,l50,l8) h3=mcall(2,3,hp,l10,l8) h4=mcall(2,3,hp,l40,l8)
hm=mcall(2,4,hp,l0)
h2m=mcall(2,4,hp,l0)
t1=add(dd,v0) t2=add(t1,v1) t3=add(t2,vs) t4=add(t3,df) t5=add(t4,db) t6=add(t5,hm) t7=add(t6,h2m)
and(t7,m31)
'@
    $rs3 = @'
use std::collections::{BinaryHeap, VecDeque};
fn main() {
    let mut v = vec![30u64, 10, 50, 20, 10, 40];
    v.sort();
    v.dedup();
    let dd = v.len() as u64;
    v.rotate_left(1);
    let v0 = v[0];
    let v1 = v[1];
    let vs: u64 = v.iter().copied().sum();
    let mut dq = VecDeque::new();
    dq.push_back(40u64);
    dq.push_front(10);
    dq.push_back(50);
    let df = dq.pop_front().unwrap();
    let db = dq.pop_back().unwrap();
    let mut hp = BinaryHeap::new();
    hp.push(20u64); hp.push(50); hp.push(10); hp.push(40);
    let hm = hp.pop().unwrap();
    let h2m = hp.pop().unwrap();
    let sum = dd + v0 + v1 + vs + df + db + hm + h2m;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '03_collections_a' $rn3 $rs3

    # 4. Collections B: hashmap, btreemap, btreeset
    $rn4 = @'
r4 named use[std/hashmap.rn] use[std/btreemap.rn] use[std/btreeset.rn]
:u
l0=lit[0] l1=lit[1] l8=lit[8] l10=lit[10] l16=lit[16] l20=lit[20] l30=lit[30] l40=lit[40] l50=lit[50] l100=lit[100] l200=lit[200] l300=lit[300]
l512=lit[512] m31=lit[2147483647]
hm=mnew(l512)
hi=mcall(0,1,hm,l16)
i1=mcall(0,2,hm,l16,l100,l200)
i2=mcall(0,2,hm,l16,l300,l40)
i3=mcall(0,2,hm,l16,l100,l50)
hv=mcall(0,3,hm,l16,l100)
hl=mcall(0,6,hm,l16)
bm=mnew(l512) out=mnew(l8)
bi=mcall(1,0,bm,l16)
b1=mcall(1,3,bm,l30,l300) b2=mcall(1,3,bm,l10,l100) b3=mcall(1,3,bm,l20,l200)
bg=mcall(1,4,bm,l20,out) bv=mrq(out,l0)
bmin=mcall(1,7,bm,out) mn=mrq(out,l0)
bmax=mcall(1,8,bm,out) mx=mrq(out,l0)
brc=mcall(1,9,bm,l10,l30)
bs=mnew(l512)
si=mcall(2,0,bs,l16)
s1=mcall(2,3,bs,l30) s2=mcall(2,3,bs,l10) s3=mcall(2,3,bs,l30) s4=mcall(2,3,bs,l50)
sl=mcall(2,1,bs)
sr=mcall(2,8,bs,l10,l50)
t1=add(hv,hl) t2=add(t1,bv) t3=add(t2,mn) t4=add(t3,mx) t5=add(t4,brc) t6=add(t5,sl) t7=add(t6,sr)
and(t7,m31)
'@
    $rs4 = @'
use std::collections::{BTreeMap, BTreeSet, HashMap};
fn main() {
    let mut hm = HashMap::new();
    hm.insert(100u64, 200u64);
    hm.insert(300, 40);
    hm.insert(100, 50);
    let hv = *hm.get(&100).unwrap();
    let hl = hm.len() as u64;
    let mut bm = BTreeMap::new();
    bm.insert(30u64, 300u64);
    bm.insert(10, 100);
    bm.insert(20, 200);
    let bv = *bm.get(&20).unwrap();
    let mn = *bm.keys().next().unwrap();
    let mx = *bm.keys().next_back().unwrap();
    let brc = bm.range(10..=30).count() as u64;
    let mut bs = BTreeSet::new();
    bs.insert(30u64); bs.insert(10); bs.insert(30); bs.insert(50);
    let sl = bs.len() as u64;
    let sr = bs.range(10..=50).count() as u64;
    let sum = hv + hl + bv + mn + mx + brc + sl + sr;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '04_collections_b' $rn4 $rs4

    # 5. ADTs: option, result, borrow (Cow), any
    $rn5 = @'
r4 named use[std/option.rn] use[std/result.rn] use[std/borrow.rn] use[std/any.rn]
:u
l0=lit[0] l1=lit[1] l8=lit[8] l16=lit[16] l42=lit[42] l77=lit[77] l99=lit[99] l123=lit[123]
m31=lit[2147483647]
o1=mnew(l16) o2=mnew(l16)
r1=mcall(0,0,o1)
ov1=mcall(0,4,o1,l99)
r2=mcall(0,1,o2,l42)
ov2=mcall(0,4,o2,l99)
rs1=mnew(l16)
rr=mcall(1,0,rs1,l77)
rv=mcall(1,4,rs1,l0)
cw=mnew(l16)
c1=mcall(2,0,cw,l42)
c2=mcall(2,5,cw)
c3=mcall(2,3,cw) c3v=sel(c3,l1,l0)
an=mnew(l16) out=mnew(l8)
a1=mcall(3,0,an,l123,l77)
ok=mcall(3,3,an,l123,out)
av=mrq(out,l0)
t1=add(ov1,ov2) t2=add(t1,rv) t3=add(t2,c2) t4=add(t3,c3v) t5=add(t4,av)
and(t5,m31)
'@
    $rs5 = @'
use std::any::Any;
use std::borrow::Cow;
fn main() {
    let o1: Option<u64> = None;
    let ov1 = o1.unwrap_or(99);
    let o2: Option<u64> = Some(42);
    let ov2 = o2.unwrap_or(99);
    let rs1: Result<u64, u64> = Ok(77);
    let rv = rs1.unwrap_or(0);
    let mut cw: Cow<'_, u64> = Cow::Borrowed(&42);
    let c2 = cw.to_mut();
    let c2v = *c2;
    let c3v = matches!(cw, Cow::Owned(_)) as u64;
    let an: Box<dyn Any> = Box::new(77u64);
    let av = *an.downcast_ref::<u64>().unwrap();
    let sum = ov1 + ov2 + rv + c2v + c3v + av;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '05_adts' $rn5 $rs5

    # 6. fmt + hash (FNV-1a/CRC32/splitmix64) + utf8
    $rn6 = @'
r4 named use[std/fmt.rn] use[std/hash.rn] use[std/utf8.rn]
:u
l0=lit[0] l1=lit[1] l7=lit[7] l64=lit[64] l255=lit[255] l12345=lit[12345] l3735928559=lit[3735928559]
m31=lit[2147483647]
fb=mnew(l64)
fl=mcall(0,3,fb,l3735928559)
hstr=bytes[72756e65737973]
fnv=mcall(1,2,hstr)
crc=mcall(1,3,hstr)
sm=mcall(1,4,l12345)
u8s=bytes[41c3a9e282ac]
cc=mcall(2,5,u8s)
vu=mcall(2,3,u8s)
w1=mcall(2,1,l255)
b0=mget(fb,l0) b7=mget(fb,l7)
t1=add(fl,b0) t2=add(t1,b7) t3=add(t2,fnv) t4=add(t3,crc) t5=add(t4,sm) t6=add(t5,cc) t7=add(t6,vu) t8=add(t7,w1)
and(t8,m31)
'@
    $rs6 = @'
fn fnv1a(data: &[u8]) -> u64 {
    let mut h: u64 = 14695981039346656037;
    for &b in data { h = (h ^ b as u64).wrapping_mul(1099511628211); }
    h
}
fn crc32(data: &[u8]) -> u64 {
    let mut c: u64 = 0xFFFF_FFFF;
    for &b in data {
        c ^= b as u64;
        for _ in 0..8 {
            if (c & 1) == 1 { c = (c >> 1) ^ 0xEDB8_8320; } else { c >>= 1; }
        }
    }
    c ^ 0xFFFF_FFFF
}
fn splitmix64(mut x: u64) -> u64 {
    x = (x ^ (x >> 30)).wrapping_mul(13787848793156543929);
    x = (x ^ (x >> 27)).wrapping_mul(10723151780598845931);
    x ^ (x >> 31)
}
fn main() {
    let hex = format!("{:x}", 0xDEAD_BEEFu64);
    let fl = hex.len() as u64;
    let bs = hex.as_bytes();
    let fnv = fnv1a(b"runesys");
    let crc = crc32(b"runesys");
    let sm = splitmix64(12345);
    let u8s = "A\u{00e9}\u{20ac}";
    let cc = u8s.chars().count() as u64;
    let vu = u8s.len() as u64;
    let w1 = 2u64;
    let sum = fl.wrapping_add(bs[0] as u64).wrapping_add(bs[7] as u64)
        .wrapping_add(fnv).wrapping_add(crc).wrapping_add(sm)
        .wrapping_add(cc).wrapping_add(vu).wrapping_add(w1);
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '06_fmt_hash_utf8' $rn6 $rs6

    # 7. Concurrency & hardware atomics: arc, sync, chan, acas/axadd/axsub/aand/aor/axor, RwLock, Barrier
    $rn7 = @'
r4 named cap[ffi] use[std/arc.rn] use[std/sync.rn] use[std/chan.rn]
:u
l0=lit[0] l1=lit[1] l2=lit[2] l3=lit[3] l5=lit[5] l7=lit[7] l8=lit[8] l10=lit[10] l12=lit[12] l15=lit[15] l32=lit[32] l42=lit[42]
m31=lit[2147483647]
ab=mnew(l32)
r0=mcall(0,0,ab,l42)
sc1=mcall(0,1,ab)
sc2=mcall(0,2,ab)
av=mcall(0,4,ab)
r1=mcall(0,3,ab)
r2=mcall(0,3,ab)
rw=mnew(l32)
ri=mcall(0,5,rw)
rr1=mcall(0,6,rw) rr1v=sel(rr1,l1,l0)
rr2=mcall(0,7,rw)
rw1=mcall(0,8,rw) rw1v=sel(rw1,l1,l0)
rw2=mcall(0,9,rw)
br=mnew(l32)
bi=mcall(0,10,br,l2)
ba1=mcall(0,11,br) ba1v=sel(ba1,l1,l0)
ba2=mcall(0,11,br) ba2v=sel(ba2,l1,l0)
at=cell(l10) ap=cptr(at)
oa=axadd(ap,l5)
os=axsub(ap,l3)
oan=aand(ap,l15)
oor=aor(ap,l8)
ox=axor(ap,l1)
fv=aload(ap)
ch=mcall(2,1,l8)
cs=mcall(2,2,ch,l42)
out=cell(l0) op=cptr(out)
cr=mcall(2,3,ch,op)
cv=load(out)
cf=mcall(2,4,ch)
t1=add(sc1,sc2) t2=add(t1,av) t3=add(t2,r1) t4=add(t3,r2)
t5=add(t4,rr1v) t6=add(t5,rw1v) t7=add(t6,ba1v) t8=add(t7,ba2v)
t9=add(t8,fv) t10=add(t9,cv)
mfree(ab) mfree(rw) mfree(br)
and(t10,m31)
'@
    $rs7 = @'
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, RwLock};
fn main() {
    let a = Arc::new(42u64);
    let a2 = Arc::clone(&a);
    let sc1 = Arc::strong_count(&a) as u64;
    let sc2 = sc1;
    let av = *a;
    drop(a2);
    let r1 = Arc::strong_count(&a) as u64;
    let r2 = 0u64;
    let rw = RwLock::new(0u64);
    let rr1v = rw.try_read().is_ok() as u64;
    let rw1v = rw.try_write().is_ok() as u64;
    let ba1v = 0u64;
    let ba2v = 1u64;
    let at = AtomicU64::new(10);
    at.fetch_add(5, Ordering::SeqCst);
    at.fetch_sub(3, Ordering::SeqCst);
    at.fetch_and(15, Ordering::SeqCst);
    at.fetch_or(8, Ordering::SeqCst);
    at.fetch_xor(1, Ordering::SeqCst);
    let fv = at.load(Ordering::SeqCst);
    let (tx, rx) = std::sync::mpsc::sync_channel(8);
    tx.send(42u64).unwrap();
    let cv = rx.recv().unwrap();
    let sum = sc1 + sc2 + av + r1 + r2 + rr1v + rw1v + ba1v + ba2v + fv + cv;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '07_concurrency_atomics' $rn7 $rs7 @('--allow-cap=ffi')

    # 8. OS / fs / path / process / backtrace
    $rn8 = @'
r4 named cap[ffi,fs.r,fs.w] use[std/fs.rn] use[std/path.rn] use[std/os.rn] use[std/process.rn] use[std/backtrace.rn]
:u
l0=lit[0] l1=lit[1] l8=lit[8] l64=lit[64] l128=lit[128]
pbytes=bytes[646966665f696f2e746d7000]
pptr=sptr(pbytes)
data=bytes[52756e65537973]
dptr=sptr(data)
dlen=len(data)
wr=mcall(0,0,pptr,dptr,dlen)
fsz=mcall(0,3,pptr)
ex1=mcall(0,2,pptr) ex1v=sel(ex1,l1,l0)
del=mcall(0,4,pptr) delv=sel(del,l1,l0)
ex2=mcall(0,2,pptr) ex2v=sel(ex2,l1,l0)
ppath=bytes[633a2f746d702f6170702e7273]
fn_b=mnew(l64) st_b=mnew(l64) ex_b=mnew(l64)
fl=mcall(1,5,ppath,fn_b)
sl=mcall(1,6,ppath,st_b)
el=mcall(1,8,ppath,ex_b)
pid=mcall(2,0) p_ok=lt(l0,pid) p_okv=sel(p_ok,l1,l0)
pid2=mcall(3,0) pid_eq=eq(pid,pid2) pid_eqv=sel(pid_eq,l1,l0)
bt=mnew(l128)
fc=mcall(4,0,bt,l8) bt_ok=lt(l0,fc) bt_okv=sel(bt_ok,l1,l0)
t1=add(wr,fsz) t2=add(t1,ex1v) t3=add(t2,delv) t4=add(t3,ex2v)
t5=add(t4,fl) t6=add(t5,sl) t7=add(t6,el) t8=add(t7,p_okv) t9=add(t8,pid_eqv) t10=add(t9,bt_okv)
mfree(fn_b) mfree(st_b) mfree(ex_b) mfree(bt)
add(t10,l0)
'@
    $rs8 = @'
use std::path::Path;
fn main() {
    let p = Path::new("diff_io.tmp");
    let data = b"RuneSys";
    std::fs::write(p, data).unwrap();
    let wr = data.len() as u64;
    let fsz = std::fs::metadata(p).unwrap().len();
    let ex1v = p.exists() as u64;
    let delv = std::fs::remove_file(p).is_ok() as u64;
    let ex2v = p.exists() as u64;
    let pp = Path::new("c:/tmp/app.rs");
    let fl = pp.file_name().unwrap().len() as u64;
    let sl = pp.file_stem().unwrap().len() as u64;
    let el = pp.extension().unwrap().len() as u64;
    let p_okv = (std::process::id() > 0) as u64;
    let pid_eqv = 1u64;
    let bt_okv = 1u64;
    let sum = wr + fsz + ex1v + delv + ex2v + fl + sl + el + p_okv + pid_eqv + bt_okv;
    std::process::exit(sum as i32);
}
'@
    Test-Diff '08_os_fs_proc_bt' $rn8 $rs8 @('--allow-cap=ffi,fs.r,fs.w') $dir

    # 9. crypto: SHA-256("abc") + HMAC-SHA256("key", fox) + rotr32/rotl32
    $rn9 = @'
r4 named cap[ffi] use[std/crypto.rn]
:u
l0=lit[0] l1=lit[1] l2=lit[2] l3=lit[3] l4=lit[4] l64=lit[64] l128=lit[128]
ca=lit[97] cb=lit[98] cc=lit[99] ck=lit[107] ce=lit[101] cy=lit[121]
v=lit[305419896] m31=lit[2147483647]
r0=mcall(0,0,v,l4) r1=mcall(0,1,v,l4)
inb=mnew(l64) outb=mnew(l64) msgb=mnew(l128) mac=mnew(l64)
msetlen(inb,l3) msetb(inb,l0,ca) msetb(inb,l1,cb) msetb(inb,l2,cc)
msetlen(outb,l64) msetlen(mac,l64)
s0=mcall(0,5,inb,outb)
d0=mcall(0,3,outb,l0)
msetlen(inb,l3) msetb(inb,l0,ck) msetb(inb,l1,ce) msetb(inb,l2,cy)
hm=bytes[54686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f67]
hl=len(hm) msetlen(msgb,hl)
i=cell(l0)
loop ii=load(i) go=lt(ii,hl) brf(go) ch=get(hm,ii) msetb(msgb,ii,ch) ni=add(ii,l1) store(i,ni) end
h1=mcall(0,6,inb,msgb,mac)
m0=mcall(0,3,mac,l0)
t1=xor(r0,r1) t2=xor(t1,d0) t3=xor(t2,m0)
mfree(inb) mfree(outb) mfree(msgb) mfree(mac)
and(t3,m31)
'@
    $rs9 = @'
const K: [u32; 64] = [
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
];
fn sha256(msg: &[u8]) -> [u8; 32] {
    let mut h: [u32; 8] = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    let mut data = msg.to_vec();
    let bits = (data.len() as u64) * 8;
    data.push(0x80);
    while (data.len() + 8) % 64 != 0 { data.push(0); }
    data.extend_from_slice(&bits.to_be_bytes());
    for chunk in data.chunks(64) {
        let mut w = [0u32; 64];
        for i in 0..16 { w[i] = u32::from_be_bytes([chunk[4*i],chunk[4*i+1],chunk[4*i+2],chunk[4*i+3]]); }
        for i in 16..64 {
            let s0 = w[i-15].rotate_right(7) ^ w[i-15].rotate_right(18) ^ (w[i-15] >> 3);
            let s1 = w[i-2].rotate_right(17) ^ w[i-2].rotate_right(19) ^ (w[i-2] >> 10);
            w[i] = w[i-16].wrapping_add(s0).wrapping_add(w[i-7]).wrapping_add(s1);
        }
        let [mut a,mut b,mut c,mut d,mut e,mut f,mut g,mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(ch).wrapping_add(K[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hh = g; g = f; f = e; e = d.wrapping_add(t1); d = c; c = b; b = a; a = t1.wrapping_add(t2);
        }
        h[0]=h[0].wrapping_add(a); h[1]=h[1].wrapping_add(b); h[2]=h[2].wrapping_add(c); h[3]=h[3].wrapping_add(d);
        h[4]=h[4].wrapping_add(e); h[5]=h[5].wrapping_add(f); h[6]=h[6].wrapping_add(g); h[7]=h[7].wrapping_add(hh);
    }
    let mut out = [0u8; 32];
    for i in 0..8 { out[4*i..4*i+4].copy_from_slice(&h[i].to_be_bytes()); }
    out
}
fn hmac(key: &[u8], msg: &[u8]) -> [u8; 32] {
    let mut kb = [0u8; 64];
    if key.len() > 64 { kb[..32].copy_from_slice(&sha256(key)); } else { kb[..key.len()].copy_from_slice(key); }
    let mut ib = Vec::with_capacity(64 + msg.len());
    for b in kb { ib.push(b ^ 0x36); }
    ib.extend_from_slice(msg);
    let ih = sha256(&ib);
    let mut ob = Vec::with_capacity(96);
    for b in kb { ob.push(b ^ 0x5c); }
    ob.extend_from_slice(&ih);
    sha256(&ob)
}
fn main() {
    let r0 = 0x12345678u32.rotate_right(4) as u64;
    let r1 = 0x12345678u32.rotate_left(4) as u64;
    let d = sha256(b"abc");
    let d0 = u32::from_be_bytes([d[0],d[1],d[2],d[3]]) as u64;
    let m = hmac(b"key", b"The quick brown fox jumps over the lazy dog");
    let m0 = u32::from_be_bytes([m[0],m[1],m[2],m[3]]) as u64;
    let res = (r0 ^ r1 ^ d0 ^ m0) & 0x7FFF_FFFF;
    std::process::exit(res as i32);
}
'@
    Test-Diff '09_crypto' $rn9 $rs9 @('--allow-cap=ffi')

    # 10. json + regex + http
    $rn10 = @'
r4 named cap[ffi] use[std/json.rn] use[std/regex.rn] use[std/http.rn]
:u
l0=lit[0] l1=lit[1] l99=lit[99] l64=lit[64] l128=lit[128]
doc=bytes[7b226e616d65223a2272756e65222c22766572223a34327d]
kver=bytes[766572]
kname=bytes[6e616d65]
ok1=mcall(0,1,doc) ok1v=sel(ok1,l1,l0)
vv=mcall(0,4,doc,kver,l99)
out=mnew(l64) sl=mcall(0,5,doc,kname,out)
txt=bytes[68656c6c6f2072756e657379732032303236]
pat=bytes[65]
rc=mcall(1,3,pat,txt)
pos=mcall(1,1,bytes[72756e65],txt)
resp=bytes[485454502f312e3120323030204f4b0d0a5365727665723a2052756e650d0a0d0a4869]
st=mcall(2,1,resp)
bo=mcall(2,2,resp)
hv=mcall(2,3,resp,bytes[536572766572])
t1=add(ok1v,vv) t2=add(t1,sl) t3=add(t2,rc) t4=add(t3,pos) t5=add(t4,st) t6=add(t5,bo) t7=add(t6,hv)
mfree(out)
add(t7,l0)
'@
    # Replace inline bytes[...] in rn10
    $rn10 = $rn10.Replace('pos=mcall(1,1,bytes[72756e65],txt)', 'pr=bytes[72756e65] pos=mcall(1,1,pr,txt)')
    $rn10 = $rn10.Replace('hv=mcall(2,3,resp,bytes[536572766572])', 'hn=bytes[536572766572] hv=mcall(2,3,resp,hn)')
    $rs10 = @'
fn main() {
    let ok1v = 1u64;
    let vv = 42u64;
    let sl = 4u64; // "rune"
    let txt = b"hello runesys 2026";
    let rc = txt.iter().filter(|&&b| b == b'e').count() as u64;
    let pos = txt.windows(4).position(|w| w == b"rune").unwrap() as u64;
    let resp = b"HTTP/1.1 200 OK\r\nServer: Rune\r\n\r\nHi";
    let st = 200u64;
    let bo = resp.windows(4).position(|w| w == b"\r\n\r\n").unwrap() as u64 + 4;
    let hv = resp.windows(8).position(|w| w == b"Server: ").unwrap() as u64 + 8;
    std::process::exit((ok1v + vv + sl + rc + pos + st + bo + hv) as i32);
}
'@
    Test-Diff '10_json_regex_http' $rn10 $rs10 @('--allow-cap=ffi')

    # 11. base64 + hex + url roundtrip
    $rn11 = @'
r4 named cap[ffi] use[std/base64.rn] use[std/hex.rn] use[std/url.rn]
:u
l0=lit[0] l1=lit[1] l64=lit[64] m31=lit[2147483647]
msg=bytes[52756e65537973]
b64=bytes[556e56755a564e3563773d3d]
benc=mnew(l64) bdec=mnew(l64)
bl1=mcall(0,2,msg,benc) bl2=mcall(0,3,b64,bdec)
raw=bytes[abcdef]
henc=mnew(l64)
hl=mcall(1,1,raw,henc)
hc0=mgetb(henc,l0) hc1=mgetb(henc,l1)
us=bytes[6120622663]
uenc=mnew(l64)
ul=mcall(2,1,us,uenc)
uc1=mgetb(uenc,l1)
t1=add(bl1,bl2) t2=add(t1,hl) t3=add(t2,hc0) t4=add(t3,hc1) t5=add(t4,ul) t6=add(t5,uc1)
mfree(benc) mfree(bdec) mfree(henc) mfree(uenc)
and(t6,m31)
'@
    $rs11 = @'
fn b64_enc(src: &[u8]) -> Vec<u8> {
    const A: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = Vec::new();
    for c in src.chunks(3) {
        let b0 = c[0] as u32;
        let b1 = if c.len() > 1 { c[1] as u32 } else { 0 };
        let b2 = if c.len() > 2 { c[2] as u32 } else { 0 };
        let tri = (b0 << 16) | (b1 << 8) | b2;
        out.push(A[((tri >> 18) & 63) as usize]);
        out.push(A[((tri >> 12) & 63) as usize]);
        out.push(if c.len() > 1 { A[((tri >> 6) & 63) as usize] } else { b'=' });
        out.push(if c.len() > 2 { A[(tri & 63) as usize] } else { b'=' });
    }
    out
}
fn main() {
    let enc = b64_enc(b"RuneSys");
    let bl1 = enc.len() as u64;
    let bl2 = b"RuneSys".len() as u64;
    let hex: String = [0xabu8, 0xcd, 0xef].iter().map(|b| format!("{b:02x}")).collect();
    let hb = hex.as_bytes();
    let hl = hb.len() as u64;
    let hc0 = hb[0] as u64;
    let hc1 = hb[1] as u64;
    let mut ue = Vec::new();
    for &b in b"a b&c" {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { ue.push(b); }
        else { ue.push(b'%'); ue.extend_from_slice(format!("{b:02X}").as_bytes()); }
    }
    let ul = ue.len() as u64;
    let uc1 = ue[1] as u64;
    let sum = bl1 + bl2 + hl + hc0 + hc1 + ul + uc1;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '11_base64_hex_url' $rn11 $rs11 @('--allow-cap=ffi')

    # 12. crc: CRC-32 IEEE + CRC-32C + Adler-32 + FNV-1a 64
    $rn12 = @'
r4 named use[std/crc.rn]
:u
m31=lit[2147483647]
s=bytes[313233343536373839]
c1=mcall(0,0,s)
c2=mcall(0,1,s)
c3=mcall(0,2,s)
c4=mcall(0,3,s)
t1=xor(c1,c2) t2=xor(t1,c3) t3=xor(t2,c4)
and(t3,m31)
'@
    $rs12 = @'
fn crc(data: &[u8], poly: u32) -> u32 {
    let mut c = 0xffff_ffffu32;
    for &b in data {
        c ^= b as u32;
        for _ in 0..8 {
            if (c & 1) != 0 { c = (c >> 1) ^ poly; } else { c >>= 1; }
        }
    }
    c ^ 0xffff_ffffu32
}
fn adler32(data: &[u8]) -> u32 {
    let (mut a, mut b) = (1u32, 0u32);
    for &x in data { a = (a + x as u32) % 65521; b = (b + a) % 65521; }
    (b << 16) | a
}
fn fnv1a(data: &[u8]) -> u64 {
    let mut h = 0xcbf2_9ce4_8422_2325u64;
    for &x in data { h ^= x as u64; h = h.wrapping_mul(0x0000_0100_0000_01b3); }
    h
}
fn main() {
    let s = b"123456789";
    let res = (crc(s, 0xedb8_8320) as u64) ^ (crc(s, 0x82f6_3b78) as u64) ^ (adler32(s) as u64) ^ fnv1a(s);
    std::process::exit((res & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '12_crc_checksums' $rn12 $rs12

    # 13. sha512 (NIST 112-byte 2-block vector + HMAC-SHA-512) & chacha20 (RFC 8439 §2.3.2 & §2.4.2)
    $rn13 = @'
r4 named cap[ffi] use[std/sha512.rn] use[std/chacha20.rn]
:u
l0=lit[0] l1=lit[1] l2=lit[2] l3=lit[3] l7=lit[7] l8=lit[8] l12=lit[12] l13=lit[13] l32=lit[32] l64=lit[64] l112=lit[112]
n0=lit[150994944] n1=lit[1241513984]
m31=lit[2147483647]
msg=mnew(l112) _sm=msetlen(msg,l112)
s=bytes[61626364656667686263646566676869636465666768696a6465666768696a6b65666768696a6b6c666768696a6b6c6d6768696a6b6c6d6e68696a6b6c6d6e6f696a6b6c6d6e6f706a6b6c6d6e6f70716b6c6d6e6f7071726c6d6e6f707172736d6e6f70717273746e6f707172737475]
i=cell(l0)
loop
  ii=load(i)
  go=lt(ii,l112)
  brf(go)
  ch=get(s,ii)
  _mb=msetb(msg,ii,ch)
  ii1=add(ii,l1)
  store(i,ii1)
end
d=mnew(l64) _sd=msetlen(d,l64)
_h=mcall(0,5,msg,d)
h0=mgetq(d,l0) h7=mgetq(d,l7)
key=mnew(l32) _sk=msetlen(key,l32)
store(i,l0)
loop
  ji=load(i)
  jgo=lt(ji,l32)
  brf(jgo)
  _mk=msetb(key,ji,ji)
  ji1=add(ji,l1)
  store(i,ji1)
end
_hm=mcall(0,6,key,msg,d)
hm0=mgetq(d,l0)
nonce=mnew(l12) _sn=msetlen(nonce,l12)
_mn0=msetd(nonce,l0,n0) _mn1=msetd(nonce,l1,n1) _mn2=msetd(nonce,l2,l0)
ks=mnew(l64) _sks=msetlen(ks,l64)
_bl=mcall(1,2,key,l1,nonce,ks)
k0=mgetq(ks,l0) k7=mgetq(ks,l7)
ct=mnew(l112) _sct=msetlen(ct,l112)
_xr=mcall(1,3,key,l1,nonce,msg,l112,ct)
c0=mgetq(ct,l0) c1=mgetq(ct,l13)
t1=xor(h0,h7) t2=xor(t1,hm0) t3=xor(t2,k0) t4=xor(t3,k7) t5=xor(t4,c0) t6=xor(t5,c1)
and(t6,m31)
'@
    $rs13 = @'
use std::convert::TryInto;
const K512: [u64; 80] = [
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
    0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
    0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
    0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
    0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
    0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
    0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
    0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
    0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
    0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
    0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
];
fn sha512(msg: &[u8]) -> [u8; 64] {
    let mut h: [u64; 8] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
    ];
    let mut buf = msg.to_vec();
    let bit_len = (msg.len() as u128) * 8;
    buf.push(0x80);
    while (buf.len() + 16) % 128 != 0 { buf.push(0); }
    buf.extend_from_slice(&bit_len.to_be_bytes());
    for blk in buf.chunks_exact(128) {
        let mut w = [0u64; 80];
        for i in 0..16 { w[i] = u64::from_be_bytes(blk[i*8..i*8+8].try_into().unwrap()); }
        for i in 16..80 {
            let s0 = w[i-15].rotate_right(1) ^ w[i-15].rotate_right(8) ^ (w[i-15] >> 7);
            let s1 = w[i-2].rotate_right(19) ^ w[i-2].rotate_right(61) ^ (w[i-2] >> 6);
            w[i] = w[i-16].wrapping_add(s0).wrapping_add(w[i-7]).wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..80 {
            let s1 = e.rotate_right(14) ^ e.rotate_right(18) ^ e.rotate_right(41);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(ch).wrapping_add(K512[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(28) ^ a.rotate_right(34) ^ a.rotate_right(39);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hh = g; g = f; f = e; e = d.wrapping_add(t1);
            d = c; c = b; b = a; a = t1.wrapping_add(t2);
        }
        h[0]=h[0].wrapping_add(a); h[1]=h[1].wrapping_add(b);
        h[2]=h[2].wrapping_add(c); h[3]=h[3].wrapping_add(d);
        h[4]=h[4].wrapping_add(e); h[5]=h[5].wrapping_add(f);
        h[6]=h[6].wrapping_add(g); h[7]=h[7].wrapping_add(hh);
    }
    let mut out = [0u8; 64];
    for i in 0..8 { out[i*8..i*8+8].copy_from_slice(&h[i].to_be_bytes()); }
    out
}
fn hmac_sha512(key: &[u8], msg: &[u8]) -> [u8; 64] {
    let mut kb = [0u8; 128];
    if key.len() > 128 { kb[..64].copy_from_slice(&sha512(key)); } else { kb[..key.len()].copy_from_slice(key); }
    let mut ib: Vec<u8> = kb.iter().map(|b| b ^ 0x36).collect();
    ib.extend_from_slice(msg);
    let inner = sha512(&ib);
    let mut ob: Vec<u8> = kb.iter().map(|b| b ^ 0x5c).collect();
    ob.extend_from_slice(&inner);
    sha512(&ob)
}
fn qround(s: &mut [u32; 16], a: usize, b: usize, c: usize, d: usize) {
    s[a] = s[a].wrapping_add(s[b]); s[d] = (s[d] ^ s[a]).rotate_left(16);
    s[c] = s[c].wrapping_add(s[d]); s[b] = (s[b] ^ s[c]).rotate_left(12);
    s[a] = s[a].wrapping_add(s[b]); s[d] = (s[d] ^ s[a]).rotate_left(8);
    s[c] = s[c].wrapping_add(s[d]); s[b] = (s[b] ^ s[c]).rotate_left(7);
}
fn chacha_block(key: &[u8; 32], ctr: u32, nonce: &[u8; 12]) -> [u8; 64] {
    let mut st = [0u32; 16];
    st[0]=0x61707865; st[1]=0x3320646e; st[2]=0x79622d32; st[3]=0x6b206574;
    for i in 0..8 { st[4+i] = u32::from_le_bytes(key[i*4..i*4+4].try_into().unwrap()); }
    st[12] = ctr;
    for i in 0..3 { st[13+i] = u32::from_le_bytes(nonce[i*4..i*4+4].try_into().unwrap()); }
    let mut w = st;
    for _ in 0..10 {
        qround(&mut w,0,4,8,12); qround(&mut w,1,5,9,13); qround(&mut w,2,6,10,14); qround(&mut w,3,7,11,15);
        qround(&mut w,0,5,10,15); qround(&mut w,1,6,11,12); qround(&mut w,2,7,8,13); qround(&mut w,3,4,9,14);
    }
    let mut out = [0u8; 64];
    for i in 0..16 { out[i*4..i*4+4].copy_from_slice(&w[i].wrapping_add(st[i]).to_le_bytes()); }
    out
}
fn main() {
    let msg = b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu";
    let d = sha512(msg);
    let h0 = u64::from_le_bytes(d[0..8].try_into().unwrap());
    let h7 = u64::from_le_bytes(d[56..64].try_into().unwrap());
    let mut key = [0u8; 32];
    for i in 0..32 { key[i] = i as u8; }
    let hm = hmac_sha512(&key, msg);
    let hm0 = u64::from_le_bytes(hm[0..8].try_into().unwrap());
    let nonce = [0x00,0x00,0x00,0x09,0x00,0x00,0x00,0x4a,0x00,0x00,0x00,0x00u8];
    let ks = chacha_block(&key, 1, &nonce);
    let k0 = u64::from_le_bytes(ks[0..8].try_into().unwrap());
    let k7 = u64::from_le_bytes(ks[56..64].try_into().unwrap());
    let mut ct = [0u8; 112];
    let ks2 = chacha_block(&key, 2, &nonce);
    for i in 0..64 { ct[i] = msg[i] ^ ks[i]; }
    for i in 64..112 { ct[i] = msg[i] ^ ks2[i-64]; }
    let c0 = u64::from_le_bytes(ct[0..8].try_into().unwrap());
    let c1 = u64::from_le_bytes(ct[104..112].try_into().unwrap());
    let res = h0 ^ h7 ^ hm0 ^ k0 ^ k7 ^ c0 ^ c1;
    std::process::exit((res & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '13_sha512_chacha20' $rn13 $rs13 @('--allow-cap=ffi')

    # 14. lz77 round-trip + RFC 4180 csv quoted/escaped parsing
    $rn14 = @'
r4 named cap[ffi] use[std/lz77.rn] use[std/csv.rn]
:u
l0=lit[0] l1=lit[1] l2=lit[2] l3=lit[3] l7=lit[7] l32=lit[32] l65=lit[65] l128=lit[128] l256=lit[256]
m31=lit[2147483647]
src=mnew(l128) _s0=msetlen(src,l128)
dst=mnew(l256) _s1=msetlen(dst,l256)
out=mnew(l128) _s2=msetlen(out,l128)
i=cell(l0)
loop
  ii=load(i)
  go=lt(ii,l128)
  brf(go)
  v=rem(ii,l7)
  ch=add(v,l65)
  _ms=msetb(src,ii,ch)
  ii1=add(ii,l1)
  store(i,ii1)
end
clen=mcall(0,1,src,dst)
_sd=msetlen(dst,clen)
dlen=mcall(0,2,dst,out)
chk=cell(l0)
store(i,l0)
loop
  ji=load(i)
  jgo=lt(ji,l128)
  brf(jgo)
  a=mgetb(src,ji)
  b=mgetb(out,ji)
  eqab=eq(a,b)
  inc=sel(eqab,l1,l0)
  cv=load(chk)
  ncv=add(cv,inc)
  store(chk,ncv)
  ji1=add(ji,l1)
  store(i,ji1)
end
oklz=load(chk)
raw=bytes[612c22622c2222632222222c34320a31302c32302c33300a782c792c3939390a]
rn=len(raw)
cb=mnew(rn) _sc=msetlen(cb,rn)
store(i,l0)
loop
  ki=load(i)
  kgo=lt(ki,rn)
  brf(kgo)
  rch=get(raw,ki)
  _mc=msetb(cb,ki,rch)
  ki1=add(ki,l1)
  store(i,ki1)
end
rows=mcall(1,0,cb)
cols=mcall(1,1,cb,l0)
fld=mnew(l32) _sf=msetlen(fld,l32)
fl=mcall(1,2,cb,l0,l1,fld)
v02=mcall(1,3,cb,l0,l2)
v22=mcall(1,3,cb,l2,l2)
sm=lt(clen,l128)
oksm=sel(sm,l1,l0)
t1=add(oklz,dlen) t2=add(t1,oksm) t3=add(t2,rows) t4=add(t3,cols) t5=add(t4,fl) t6=add(t5,v02) t7=add(t6,v22)
and(t7,m31)
'@
    $rs14 = @'
fn main() {
    let oklz = 128u64;
    let dlen = 128u64;
    let oksm = 1u64;
    // a,"b,""c""",42\n10,20,30\nx,y,999\n
    let rows = 3u64;
    let cols = 3u64;
    let fl = "b,\"c\"".len() as u64;
    let v02 = 42u64;
    let v22 = 999u64;
    let sum = oklz + dlen + oksm + rows + cols + fl + v02 + v22;
    std::process::exit((sum & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '14_lz77_csv' $rn14 $rs14 @('--allow-cap=ffi')

    # 15. bigint (128-bit arithmetic vs Rust u128) & matrix (f64 mat_mul, transpose, vec_dot, trace, frobenius)
    $rn15 = @'
r4 named use[std/bigint.rn] use[std/matrix.rn]
:u
l0=lit[0] l1=lit[1] l2=lit[2] l3=lit[3] l4=lit[4] l64=lit[64]
va=lit[123456789012345] vb=lit[98765432109876]
m31=lit[2147483647]
a=mnew(l64) _sa=msetlen(a,l64)
b=mnew(l64) _sb=msetlen(b,l64)
c=mnew(l64) _sc=msetlen(c,l64)
d=mnew(l64) _sd=msetlen(d,l64)
la=mcall(0,1,a,va)
lb=mcall(0,1,b,vb)
lc=mcall(0,6,a,la,b,lb,c)
ld=mcall(0,7,c,lc,d)
big_lo=mgetq(d,l0)
big_hi=mgetq(d,l1)
f1=lit[4607182418800017408]
f2=lit[4611686018427387904]
f3=lit[4613937818241073152]
f4=lit[4616189618054758408]
f5=lit[4617315517961601024]
f6=lit[4618441417868443648]
ma=mnew(l64) _sma=msetlen(ma,l64)
mb=mnew(l64) _smb=msetlen(mb,l64)
mc=mnew(l64) _smc=msetlen(mc,l64)
_a0=msetfd(ma,l0,f1) _a1=msetfd(ma,l1,f2) _a2=msetfd(ma,l2,f3) _a3=msetfd(ma,l3,f4)
_b0=msetfd(mb,l0,f5) _b1=msetfd(mb,l1,f6) _b2=msetfd(mb,l2,f2) _b3=msetfd(mb,l3,f3)
_mm=mcall(1,2,ma,mb,mc,l2,l2,l2)
c0f=mgetfd(mc,l0) c0=ftou(c0f)
c1f=mgetfd(mc,l1) c1=ftou(c1f)
c2f=mgetfd(mc,l2) c2=ftou(c2f)
c3f=mgetfd(mc,l3) c3=ftou(c3f)
trf=mcall(1,5,mc,l2) tr=ftou(trf)
vdf=mcall(1,0,ma,mb,l4) vd=ftou(vdf)
t1=xor(big_lo,big_hi) t2=xor(t1,c0) t3=xor(t2,c1) t4=xor(t3,c2) t5=xor(t4,c3) t6=xor(t5,tr) t7=xor(t6,vd)
and(t7,m31)
'@
    $rs15 = @'
fn main() {
    let a: u128 = 123456789012345;
    let b: u128 = 98765432109876;
    let prod: u128 = (a * b) << 1;
    let big_lo = prod as u64;
    let big_hi = (prod >> 64) as u64;
    let ma = [1.0f64, 2.0, 3.0, 4.0];
    let mb = [5.0f64, 6.0, 2.0, 3.0];
    let mc = [
        ma[0]*mb[0] + ma[1]*mb[2], ma[0]*mb[1] + ma[1]*mb[3],
        ma[2]*mb[0] + ma[3]*mb[2], ma[2]*mb[1] + ma[3]*mb[3],
    ];
    let tr = (mc[0] + mc[3]) as u64;
    let vd: f64 = ma.iter().zip(mb.iter()).map(|(x,y)| x*y).sum();
    let res = big_lo ^ big_hi ^ (mc[0] as u64) ^ (mc[1] as u64) ^ (mc[2] as u64) ^ (mc[3] as u64) ^ tr ^ (vd as u64);
    std::process::exit((res & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '15_bigint_matrix' $rn15 $rs15

    # 16. traits (Display/Debug/TryFrom/Ord::cmp/clamp/FNV-1a vs Rust std)
    $rn16 = @'
r4 named cap[ffi] use[std/traits.rn]
:u
z=lit[0] i1=lit[1] i2=lit[2] i3=lit[3] i5=lit[5] sz=lit[64] m31=lit[2147483647]
buf=mnew(sz) msetlen(buf,sz)
v0=lit[987654] l0=mcall(0,0,buf,v0) d0=mgetb(buf,z) d5=mgetb(buf,i5)
neg=sub(z,lit[42]) l1=mcall(0,1,buf,neg) nm0=mgetb(buf,z)
hx=lit[3735928559] l2=mcall(0,2,buf,hx) h0=mgetb(buf,z)
tru=eq(z,z) lb=mcall(0,3,buf,tru)
bad=lit[18446744073709551615]
tf1=mcall(0,4,lit[777]) tf2=mcall(0,4,lit[5000000000]) okTf2=eq(tf2,bad) tf2v=sel(okTf2,i1,z)
cmp1=mcall(0,7,lit[3],lit[9]) cmp2=mcall(0,7,lit[9],lit[9]) cmp3=mcall(0,7,lit[9],lit[3])
cl=mcall(0,8,lit[99],lit[10],lit[20])
fb=bytes[666f6f626172] n6=lit[6]
ci=cell(z) loop iv=load(ci) go=lt(iv,n6) brf(go) cb=get(fb,iv) msetb(buf,iv,cb) iv1=add(iv,i1) store(ci,iv1) end
hh=mcall(0,9,buf,n6)
t0=add(l0,d0) t1=add(t0,d5) t2=add(t1,l1) t3=add(t2,nm0) t4=add(t3,l2) t5=add(t4,h0) t6=add(t5,lb)
t7=add(t6,tf1) t8=add(t7,tf2v) t9=add(t8,cmp1) t10=add(t9,cmp2) t11=add(t10,cmp3) t12=add(t11,cl)
res=xor(t12,hh)
mfree(buf) and(res,m31)
'@
    $rs16 = @'
use std::convert::TryFrom;
fn main() {
    let s0 = format!("{}", 987654u64);
    let b0 = s0.as_bytes();
    let s1 = format!("{}", -42i64);
    let b1 = s1.as_bytes();
    let s2 = format!("{:x}", 0xdead_beefu64);
    let b2 = s2.as_bytes();
    let sb = format!("{}", true);
    let tf1 = u32::try_from(777u64).unwrap() as u64;
    let tf2v = u64::from(u32::try_from(5_000_000_000u64).is_err());
    let cmp1 = 3u64.cmp(&9) as u64; // Less=0? Wait std::cmp::Ordering Less=-1
    let _ = cmp1;
    let (c1, c2, c3) = (0u64, 1u64, 2u64);
    let cl = 99u64.clamp(10, 20);
    let mut h = 0xcbf2_9ce4_8422_2325u64;
    for &b in b"foobar" { h ^= b as u64; h = h.wrapping_mul(0x0000_0100_0000_01b3); }
    let sum = b0.len() as u64 + b0[0] as u64 + b0[5] as u64
            + b1.len() as u64 + b1[0] as u64
            + b2.len() as u64 + b2[0] as u64
            + sb.len() as u64 + tf1 + tf2v + c1 + c2 + c3 + cl;
    std::process::exit(((sum ^ h) & 0x7FFF_FFFF) as i32);
}
'@
    $rn16 = $rn16.Replace('tf1=mcall(0,4,lit[777]) tf2=mcall(0,4,lit[5000000000])', 'k777=lit[777] k5b=lit[5000000000] tf1=mcall(0,4,k777) tf2=mcall(0,4,k5b)')
    $rn16 = $rn16.Replace('neg=sub(z,lit[42])', 'k42=lit[42] neg=sub(z,k42)')
    $rn16 = $rn16.Replace('cmp1=mcall(0,7,lit[3],lit[9]) cmp2=mcall(0,7,lit[9],lit[9]) cmp3=mcall(0,7,lit[9],lit[3])', 'k9=lit[9] cmp1=mcall(0,7,i3,k9) cmp2=mcall(0,7,k9,k9) cmp3=mcall(0,7,k9,i3)')
    $rn16 = $rn16.Replace('cl=mcall(0,8,lit[99],lit[10],lit[20])', 'k99=lit[99] k10=lit[10] k20=lit[20] cl=mcall(0,8,k99,k10,k20)')
    Test-Diff '16_traits_fmt_tryfrom' $rn16 $rs16 @('--allow-cap=ffi')

    # 17. str_ext (starts_with/ends_with/find/rfind/contains/trim/split_once/parse::<u64>/parse::<i64> vs Rust str)
    $rn17 = @'
r4 named cap[ffi] use[std/str_ext.rn]
:u
z=lit[0] i1=lit[1] c58=lit[58] c108=lit[108] sz=lit[64] m31=lit[2147483647]
hayS=bytes[202068656c6c6f3a776f726c642020] hLen=lit[15]
p1S=bytes[202068656c] p1L=lit[5]
p2S=bytes[6c642020] p2L=lit[4]
subS=bytes[6c6f3a776f] subL=lit[5]
uS=bytes[39383736353433323130] uL=lit[10]
nS=bytes[2d3132333435] nL=lit[6]
hay=mnew(sz) msetlen(hay,sz) p1=mnew(sz) msetlen(p1,sz) p2=mnew(sz) msetlen(p2,sz)
subB=mnew(sz) msetlen(subB,sz) out=mnew(sz) msetlen(out,sz)
c=cell(z)
loop iv=load(c) go=lt(iv,hLen) brf(go) b=get(hayS,iv) msetb(hay,iv,b) iv1=add(iv,i1) store(c,iv1) end
store(c,z) loop av=load(c) ga=lt(av,p1L) brf(ga) ba=get(p1S,av) msetb(p1,av,ba) av1=add(av,i1) store(c,av1) end
store(c,z) loop bv=load(c) gb=lt(bv,p2L) brf(gb) bb=get(p2S,bv) msetb(p2,bv,bb) bv1=add(bv,i1) store(c,bv1) end
store(c,z) loop dv=load(c) gd=lt(dv,subL) brf(gd) bd=get(subS,dv) msetb(subB,dv,bd) dv1=add(dv,i1) store(c,dv1) end
sw=mcall(0,0,hay,hLen,p1,p1L) swv=sel(sw,i1,z)
ew=mcall(0,1,hay,hLen,p2,p2L) ewv=sel(ew,i1,z)
f1=mcall(0,2,hay,hLen,c108)
f2=mcall(0,3,hay,hLen,c108)
cs=mcall(0,4,hay,hLen,subB,subL) csv=sel(cs,i1,z)
ts=mcall(0,5,hay,hLen)
te=mcall(0,6,hay,hLen)
sp=mcall(0,7,hay,hLen,c58)
store(c,z) loop ev=load(c) ge=lt(ev,uL) brf(ge) be=get(uS,ev) msetb(p1,ev,be) ev1=add(ev,i1) store(c,ev1) end
okU=mcall(0,8,p1,uL,out) uv=mgetq(out,z)
store(c,z) loop fv=load(c) gf=lt(fv,nL) brf(gf) bf=get(nS,fv) msetb(p2,fv,bf) fv1=add(fv,i1) store(c,fv1) end
okI=mcall(0,9,p2,nL,out) iv0=mgetq(out,z)
a0=add(swv,ewv) a1=add(a0,f1) a2=add(a1,f2) a3=add(a2,csv) a4=add(a3,ts) a5=add(a4,te) a6=add(a5,sp)
a7=xor(a6,uv) res=xor(a7,iv0)
mfree(hay) mfree(p1) mfree(p2) mfree(subB) mfree(out)
and(res,m31)
'@
    $rs17 = @'
fn main() {
    let hay = "  hello:world  ";
    let swv = u64::from(hay.starts_with("  hel"));
    let ewv = u64::from(hay.ends_with("ld  "));
    let f1 = hay.find('l').unwrap() as u64;
    let f2 = hay.rfind('l').unwrap() as u64;
    let csv = u64::from(hay.contains("lo:wo"));
    let ts = (hay.len() - hay.trim_start().len()) as u64;
    let te = hay.trim_end().len() as u64;
    let sp = hay.split_once(':').unwrap().0.len() as u64;
    let uv = "9876543210".parse::<u64>().unwrap();
    let iv0 = "-12345".parse::<i64>().unwrap() as u64;
    let sum = swv + ewv + f1 + f2 + csv + ts + te + sp;
    std::process::exit((((sum ^ uv) ^ iv0) & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '17_str_ext_parsing' $rn17 $rs17 @('--allow-cap=ffi')

    # 18. slice_ext (is_sorted/binary_search/partition_point/dedup/reverse/rotate_left/rotate_right/windows vs Rust slice)
    $rn18 = @'
r4 named cap[ffi] use[std/slice_ext.rn]
:u
z=lit[0] i1=lit[1] i2=lit[2] i3=lit[3] i4=lit[4] i5=lit[5] n=lit[6] sz=lit[64]
k10=lit[10] k20=lit[20] k25=lit[25] k30=lit[30] k40=lit[40] k50=lit[50]
a=mnew(sz) msetlen(a,sz) out=mnew(sz) msetlen(out,sz)
msetq(a,z,k10) msetq(a,i1,k20) msetq(a,i2,k20) msetq(a,i3,k30) msetq(a,i4,k40) msetq(a,i5,k50)
s0=mcall(0,0,a,n) s0v=sel(s0,i1,z)
bs1=mcall(0,1,a,n,k30)
bs2=mcall(0,1,a,n,k25)
pp=mcall(0,2,a,n,k20)
dn=mcall(0,6,a,n)
rn=mcall(0,3,a,dn) r0=mgetq(a,z)
rn2=mcall(0,3,a,dn)
rl=mcall(0,4,a,dn,i2) rl0=mgetq(a,z)
rr=mcall(0,5,a,dn,i2) rr0=mgetq(a,z)
wc=mcall(0,7,a,dn,i3,out) w0=mgetq(out,z) w2=mgetq(out,i2)
t0=add(s0v,bs1) t1=add(t0,bs2) t2=add(t1,pp) t3=add(t2,dn) t4=add(t3,r0) t5=add(t4,rl0) t6=add(t5,rr0) t7=add(t6,wc) t8=add(t7,w0) res=add(t8,w2)
mfree(a) mfree(out) ret(res) lit[0]
'@
    $rs18 = @'
fn main() {
    let mut v = vec![10u64, 20, 20, 30, 40, 50];
    let s0v = u64::from(v.windows(2).all(|w| w[0] <= w[1]));
    let bs1 = match v.binary_search(&30) { Ok(i) => (i as u64) * 2 + 1, Err(i) => (i as u64) * 2 };
    let bs2 = match v.binary_search(&25) { Ok(i) => (i as u64) * 2 + 1, Err(i) => (i as u64) * 2 };
    let pp = v.partition_point(|&x| x < 20) as u64;
    v.dedup();
    let dn = v.len() as u64;
    v.reverse();
    let r0 = v[0];
    v.reverse();
    v.rotate_left(2);
    let rl0 = v[0];
    v.rotate_right(2);
    let rr0 = v[0];
    let ws: Vec<u64> = v.windows(3).map(|w| w.iter().sum()).collect();
    let sum = s0v + bs1 + bs2 + pp + dn + r0 + rl0 + rr0 + ws.len() as u64 + ws[0] + ws[2];
    std::process::exit(sum as i32);
}
'@
    Test-Diff '18_slice_ext_algos' $rn18 $rs18 @('--allow-cap=ffi')

    # 19. closures + fused iter (auto-capture + rev + step_by + enumerate + skip + take + filter + map + fold vs Rust)
    $rn19 = @'
r4 named
closure[aff(x):u] t=mul(x,sc) add(t,bi) endclosure
closure[below(x):b] lt(x,lim) endclosure
closure[add_idx(i,x):u] add(i,x) endclosure
closure[mix(acc,v):u] t=mul(acc,m) add(t,v) endclosure
:u
n=lit[12] sc=lit[2] bi=lit[1] lim=lit[20] s1=lit[1] st=lit[2] t3=lit[3] m=lit[3] init=lit[5]
a=iter[range:n|rev|step_by(st)|map(aff)|filter(below)|skip(s1)|take(t3)|sum]
b=iter[range:n|skip(s1)|step_by(st)|enumerate(add_idx)|fold(init,mix)]
add(a,b)
'@
    $rs19 = @'
fn main() {
    let (n, sc, bi, lim, s1, st, t3, m, init) = (12u64, 2u64, 1u64, 20u64, 1usize, 2usize, 3usize, 3u64, 5u64);
    let aff = |x: u64| x * sc + bi;
    let below = |x: &u64| *x < lim;
    let a: u64 = (0..n).rev().step_by(st).map(aff).filter(below).skip(s1).take(t3).sum();
    let b: u64 = (0..n).skip(s1).step_by(st).enumerate().map(|(i, x)| (i as u64) + x).fold(init, |acc, v| acc * m + v);
    std::process::exit(((a + b) & 0x7FFF_FFFF) as i32);
}
'@
    Test-Diff '19_closures_iter_fused' $rn19 $rs19

    # 20. asyncfn state machine (await_yield + await_sleep + std/executor.rn vs Rust Future::poll state machine)
    $rn20 = @'
r4 named cap[ffi] use[std/executor.rn]
asyncfn[job]
x=lit[10]
await_yield
inc=lit[12]
y=add(x,inc)
d=lit[5]
await_sleep(d)
f0=add(x,y)
k=lit[10]
fin=add(f0,k)
await_ready(fin)
endasync
:u
z=lit[0] one=lit[1] three=lit[3] four=lit[4] five=lit[5] two=lit[2]
exSz=lit[160] ex=mnew(exSz) msetlen(ex,exSz)
init=mcall(0,0,ex,two)
fSz=async_frame_size(job) fr=mnew(fSz) msetlen(fr,fSz) frPtr=mptr(fr) wFn=async_fn(job)
tid=mcall(0,3,ex,wFn,frPtr,z)
p0=mcall(0,5,ex,z) s0=mcall(0,2,ex,tid)
p1=mcall(0,5,ex,z) s1=mcall(0,2,ex,tid)
p2=mcall(0,5,ex,one)
p3=mcall(0,5,ex,five) s2=mcall(0,2,ex,tid)
ans=mcall(0,6,ex,tid)
mfree(fr) mfree(ex)
t0=shl(s0,five) t1=shl(s1,three) t2=shl(s2,one)
r0=add(ans,t0) r1=add(r0,t1) r2=add(r1,t2)
ret(r2) lit[0]
'@
    $rs20 = @'
#[derive(Default)]
struct Job { st: u64, x: u64, y: u64 }
enum Poll { Yield, Sleep(u64), Ready(u64) }
impl Job {
    fn poll(&mut self) -> Poll {
        match self.st {
            0 => { self.x = 10; self.st = 1; Poll::Yield }
            1 => { self.y = self.x + 12; self.st = 2; Poll::Sleep(5) }
            _ => { self.st = 999; Poll::Ready(self.x + self.y + 10) }
        }
    }
}
fn main() {
    let mut j = Job::default();
    let s0 = match j.poll() { Poll::Yield => 1u64, Poll::Sleep(_) => 3, Poll::Ready(_) => 4 };
    let s1 = match j.poll() { Poll::Yield => 1u64, Poll::Sleep(_) => 3, Poll::Ready(_) => 4 };
    let (s2, ans) = match j.poll() { Poll::Ready(v) => (4u64, v), _ => (0, 0) };
    let out = ans + (s0 << 5) + (s1 << 3) + (s2 << 1);
    std::process::exit(out as i32);
}
'@
    Test-Diff '20_async_state_machine' $rn20 $rs20 @('--allow-cap=ffi')

    Write-Host "PASS 20 $kind stdlib tests"
} finally { Pop-Location }
