# RuneSys Rust-Parity Verification Suite (Phases 1-3)
# Usage:
#   .\tests\rust_parity.ps1
#   .\tests\rust_parity.ps1 -Compiler bootstrap\out\runec_opt.exe
#   .\tests\rust_parity.ps1 -WithNetwork   # also runs live loopback HTTP registry + rune_fetch test
param(
    [string]$Compiler = '.\runec.exe',
    [switch]$WithNetwork,
    [switch]$NativeOnly
)
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc = (Resolve-Path -LiteralPath $Compiler).Path
    $dir = 'bootstrap/out/rust_parity_' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $stats = @{ run = 0; reject = 0; prove = 0; pkg = 0; interop = 0 }

    function Write-Fixture([string]$name, [string]$src) {
        $p = Join-Path $dir $name
        $parent = Split-Path -Parent $p
        if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        Set-Content -LiteralPath $p -Value $src -Encoding ascii
        return (Resolve-Path -LiteralPath $p).Path
    }

    function Test-Run([string]$name, [string]$src, [int]$want, [string]$caps = 'ffi', [switch]$CheckOpt, [switch]$Prove, [string]$ProveKey = '') {
        $p = Write-Fixture $name $src
        $exe = "$p.exe"
        $out = & $rc build $p -o $exe --allow-cap=$caps
        $rep = $out | ConvertFrom-Json
        if ($LASTEXITCODE -or -not $rep.built) { throw "BUILD FAIL [$name]: $out" }
        $proc = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
        if (-not $proc.WaitForExit(10000)) { $proc.Kill(); throw "TIMEOUT [$name]" }
        if ($proc.ExitCode -ne $want) { throw "EXIT FAIL [$name] def: got=$($proc.ExitCode) want=$want" }
        $stats.run++
        if ($CheckOpt) {
            $exeO = "$p.opt.exe"
            $outO = & $rc build $p -o $exeO --opt --allow-cap=$caps
            $repO = $outO | ConvertFrom-Json
            if ($LASTEXITCODE -or -not $repO.built) { throw "BUILD FAIL [$name --opt]: $outO" }
            $procO = Start-Process -FilePath $exeO -PassThru -WindowStyle Hidden
            if (-not $procO.WaitForExit(10000)) { $procO.Kill(); throw "TIMEOUT [$name --opt]" }
            if ($procO.ExitCode -ne $want) { throw "EXIT FAIL [$name --opt]: got=$($procO.ExitCode) want=$want" }
            $stats.run++
        }
        if ($Prove) {
            $prOut = & $rc prove $p --allow-cap=$caps
            $pr = $prOut | ConvertFrom-Json
            if ($LASTEXITCODE -or $pr.status -ne 'PROVED') { throw "PROVE FAIL [$name]: $prOut" }
            if ($ProveKey -and -not ($prOut -match $ProveKey)) { throw "PROVE KEY MISSING [$name]: expected /$ProveKey/ in $prOut" }
            $stats.prove++
        }
    }

    function Test-Reject([string]$name, [string]$src, [string]$wantCode, [string]$caps = 'ffi') {
        $p = Write-Fixture $name $src
        $out = & $rc check $p --allow-cap=$caps
        $rep = $out | ConvertFrom-Json
        if ($LASTEXITCODE -eq 0 -or $rep.ok -or $rep.err.code -ne $wantCode) {
            throw "REJECT FAIL [$name]: want=$wantCode got=$out"
        }
        $stats.reject++
    }

    # --- Phase 1: Ownership, multi-reborrow, return-borrows, lifetimes, drop_impl, own_struct ---
    Test-Run 'p1_reborrow_ok.rn' @'
r4 named region[nll]
:u
sz=lit[8]
zero=lit[0]
v=lit[42]
a=mnew(sz)
msetlen(a,sz)
mset(a,zero,v)
r=bmut(a)
s1=bsh(r)
s2=bsh(r)
x1=mget(s1,zero)
x2=mget(s2,zero)
mset(r,zero,x1)
mfree(a)
add(zero,x2)
'@ 42 -CheckOpt -Prove -ProveKey '"reborrows":2'

    Test-Reject 'p1_reborrow_blocked.rn' @'
r4 named region[nll]
:u
sz=lit[8]
zero=lit[0]
v=lit[42]
a=mnew(sz)
msetlen(a,sz)
r=bmut(a)
s1=bsh(r)
s2=bsh(r)
mset(r,zero,v)
x1=mget(s1,zero)
x2=mget(s2,zero)
mfree(a)
add(x1,x2)
'@ 'E_REGION_BORROW'

    $condRetSrc = @'
r4 region[nll]
mmb:m bsh0 bsh1 if2 ret3 end bsh1
:u lit[8] lit[0] lit[42] lit[1] eq33 mnew0 msetlen50 mset512 mnew0 msetlen80 mset811 mnew0 msetlen(11)0 call0584 mfree(11) mget(13)1 mfree5 mfree8 add(15)1
'@
    Test-Run 'p1_cond_ret_ok.rn' $condRetSrc 42 -CheckOpt -Prove
    $hirOut = & $rc hir (Join-Path $dir 'p1_cond_ret_ok.rn') --allow-cap=ffi
    if ($hirOut -notmatch '"borrow_mask":3' -or $hirOut -notmatch '"borrow_kind":"shared"') {
        throw "HIR FAIL [p1_cond_ret_ok]: $hirOut"
    }

    Test-Reject 'p1_cond_ret_early_a.rn' @'
r4 region[nll]
mmb:m bsh0 bsh1 if2 ret3 else ret4 end lit[0]
:u lit[8] lit[0] lit[42] lit[1] eq33 mnew0 msetlen50 mset512 mnew0 msetlen80 mset811 mnew0 msetlen(11)0 call0584 mfree5 mfree(11) mget(13)1 mfree5 mfree8 add(15)1
'@ 'E_REGION_BORROW'

    Test-Reject 'p1_cond_ret_early_b.rn' @'
r4 region[nll]
mmb:m bsh0 bsh1 if2 ret3 else ret4 end lit[0]
:u lit[8] lit[0] lit[42] lit[1] eq33 mnew0 msetlen50 mset512 mnew0 msetlen80 mset811 mnew0 msetlen(11)0 call0584 mfree8 mfree(11) mget(13)1 mfree5 mfree8 add(15)1
'@ 'E_REGION_BORROW'

    Test-Run 'p1_life_ok.rn' @'
r4 region[nll]
life[a,b:a]
mm:m bsh0
:u lit[8] lit[0] lit[42] mnew0 msetlen30 mset312 mnew0 msetlen60 call036 mget81 mfree3 mfree6 add91
'@ 42 -CheckOpt -Prove -ProveKey '"lifetime_contracts":1'

    Test-Reject 'p1_life_bad.rn' @'
r4 region[nll]
life[a,b:a]
mm:m bsh1 ret2 lit[0]
:u lit[0]
'@ 'E_REGION_LIFETIME'

    Test-Run 'p1_trait_own.rn' @'
r4 named region[nll]
trait[0:1]
trait[1:1]
super[1:0]
blanket[1:0:0]
u:u add(0,0)
impl[0:0:0]
:u sz=lit[8] v=lit[21] p=own(sz) msetlen(p,sz) r=tcall(1,0,0,v) add(r,v)
'@ 63 -CheckOpt -Prove

    Test-Run 'p1_own_drop.rn' @'
r4 named region[nll]
m:u
z=lit[0]
v=mget(0,z)
add(v,z)
:u
sz=lit[8]
p1=own(sz,0)
msetlen(p1,sz)
p2=own(sz,0)
msetlen(p2,sz)
z=lit[0]
v1=lit[10]
v2=lit[32]
mset(p1,z,v1)
mset(p2,z,v2)
a=mget(p1,z)
b=mget(p2,z)
add(a,b)
'@ 42 -CheckOpt -Prove -ProveKey '"drop_sites":2'

    Test-Run 'p1_struct_drop_impl.rn' @'
r4 named region[nll]
struct[Pair:x:8,y:8]
m:u z=lit[0] v=mget(0,z) add(v,z)
:u p1=own_struct(Pair) z=lit[0] v1=lit[42] mset(p1,z,v1) mget(p1,z)
drop_impl[Pair:0]
'@ 42 -CheckOpt -Prove -ProveKey '"drop_sites":1'

    # --- Phase 2: Complete Trait Solver ---
    Test-Run 'p2_default_use.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1,1]
default[0:1:1]
u:u c=lit[2] mul(0,c)
u:u c=lit[10] add(0,c)
impl[0:0:0,_]
:u a=lit[11] b=lit[10] r0=tcall(0,0,0,a) r1=tcall(0,1,0,b) add(r0,r1)
'@ 42 -CheckOpt

    Test-Run 'p2_default_override.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1,1]
default[0:1:1]
u:u c=lit[2] mul(0,c)
u:u c=lit[10] add(0,c)
u:u c=lit[20] add(0,c)
impl[0:0:0,2]
:u a=lit[11] b=lit[10] r0=tcall(0,0,0,a) r1=tcall(0,1,0,b) add(r0,r1)
'@ 52 -CheckOpt

    Test-Reject 'p2_default_missing.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1,1]
u:u c=lit[2] mul(0,c)
impl[0:0:0,_]
:u lit[0]
'@ 'E_TRAIT_DEFAULT'

    Test-Run 'p2_blanket_item_A1.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
trait[1:1]
blanket[1:0:0]
blanket_item[1:0:u]
u:u c=lit[21] add(0,c)
impl[0:0:0]
gfn[f:T|0+1]
A1:u
c=lit[10]
r=tcall(1,0,T,0)
add(r,c)
endgfn
:u
x=lit[11]
gcall(f,0,x)
'@ 42 -CheckOpt

    Test-Run 'p2_assoc_expand.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
trait[1:1]
blanket[1:0:0]
blanket_item[1:0:u]
u:u c=lit[21] add(0,c)
impl[0:0:0]
gfn[id:T]
T:T
add(0,0)
endgfn
:u
x=lit[21]
gcall(id,assoc(1,0),x)
'@ 42 -CheckOpt

    Test-Reject 'p2_assoc_missing.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
u:u add(0,0)
impl[0:0:0]
gfn[id:T]
T:T
add(0,0)
endgfn
:u
x=lit[21]
gcall(id,assoc(0,0),x)
'@ 'E_TRAIT_ITEM'

    Test-Run 'p2_binary_mtrait_ok.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
trait[1:1]
trait[2:1]
u:u c=lit[10] add(0,c)
u:u c=lit[20] add(0,c)
u:u c=lit[1] add(0,c)
impl[0:0:0]
impl[1:0:1]
impl[2:1:2]
gfn[mix:T|0+1,U|2]
uu:u
a=tcall(0,0,T,0)
b=tcall(1,0,T,a)
tcall(2,0,U,b)
endgfn
:u
x=lit[5]
y=lit[6]
gcall(mix,0,1,x,y)
'@ 36 -CheckOpt

    Test-Reject 'p2_binary_mtrait_miss_u.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
trait[1:1]
trait[2:1]
u:u c=lit[10] add(0,c)
u:u c=lit[20] add(0,c)
u:u c=lit[1] add(0,c)
impl[0:0:0]
impl[1:0:1]
gfn[mix:T|0+1,U|2]
uu:u
a=tcall(0,0,T,0)
b=tcall(1,0,T,a)
tcall(2,0,U,b)
endgfn
:u
x=lit[5]
y=lit[6]
gcall(mix,0,1,x,y)
'@ 'E_TRAIT_BOUND'

    Test-Reject 'p2_binary_mtrait_miss_t.rn' @'
r4 named cap[ffi]
rec[8]
trait[0:1]
trait[1:1]
trait[2:1]
u:u c=lit[10] add(0,c)
u:u c=lit[20] add(0,c)
u:u c=lit[1] add(0,c)
impl[0:0:0]
impl[2:1:2]
gfn[mix:T|0+1,U|2]
uu:u
a=tcall(0,0,T,0)
b=tcall(1,0,T,a)
tcall(2,0,U,b)
endgfn
:u
x=lit[5]
y=lit[6]
gcall(mix,0,1,x,y)
'@ 'E_TRAIT_BOUND'

    # --- Phase 3A: SemVer 2.0, features, transitive DAG, diamond, conflict, cycle, dep/feature ---
    foreach ($tc in @(
        @{ args=@(); want=42 },
        @{ args=@('--no-default-features'); want=21 },
        @{ args=@('--no-default-features','--features=fast'); want=42 }
    )) {
        $exe = Join-Path $dir ("res_$($stats.pkg).exe")
        $out = & $rc package examples/resolve/Rune.toml -o $exe @($tc.args)
        if ($LASTEXITCODE -or -not ($out | ConvertFrom-Json).built) { throw "resolve fail: $out" }
        $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne $tc.want) { throw "resolve exit got=$($p.ExitCode) want=$($tc.want)" }
        $stats.pkg++
    }
    $badF = & $rc package examples/resolve/Rune.toml -o (Join-Path $dir 'res_bad.exe') --features=nope
    if ($LASTEXITCODE -eq 0 -or ($badF | ConvertFrom-Json).err.code -ne 'E_RUNE_FEATURE') { throw "bad feature fail: $badF" }
    $stats.reject++

    $svDir = Join-Path $dir 'semver'
    New-Item -ItemType Directory -Force -Path $svDir | Out-Null
    Set-Content "$svDir/main.rn" -Encoding ascii -Value 'r4 named use[math] :u z=lit[0] mcall(0,0,z)'
    @{ 'v003.rn'=3; 'v004.rn'=4; 'v023.rn'=23; 'v029.rn'=29; 'v030.rn'=30; 'v129.rn'=129; 'v1100.rn'=110; 'v200.rn'=200 }.GetEnumerator() | ForEach-Object {
        Set-Content "$svDir/$($_.Key)" -Encoding ascii -Value "r4 u:u lit[$($_.Value)] add01"
    }
    foreach ($c in @(
        @{ req='^1.2.0'; want=110 }, @{ req='~1.2.0'; want=129 }, @{ req='>=1.2.0,<1.10.0'; want=129 },
        @{ req='=1.2.9'; want=129 }, @{ req='>1.2.9,<=1.10.0'; want=110 }, @{ req='*'; want=200 },
        @{ req='^0.2.3'; want=29 }, @{ req='^0.0.3'; want=3 }
    )) {
        Set-Content "$svDir/Rune.toml" -Encoding ascii -Value @"
[package]
name = "st"
version = "0.1.0"
entry = "main.rn"
[dependencies]
math = "$($c.req)"
[registry]
"math@0.0.3" = "v003.rn"
"math@0.0.4" = "v004.rn"
"math@0.2.3" = "v023.rn"
"math@0.2.9" = "v029.rn"
"math@0.3.0" = "v030.rn"
"math@1.2.9" = "v129.rn"
"math@1.10.0" = "v1100.rn"
"math@2.0.0" = "v200.rn"
"@
        $exe = "$svDir/sv.exe"
        if (Test-Path $exe) { Remove-Item $exe -Force }
        $out = & $rc package "$svDir/Rune.toml" -o $exe
        if ($LASTEXITCODE -or -not ($out | ConvertFrom-Json).built) { throw "semver [$($c.req)] fail: $out" }
        $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne $c.want) { throw "semver [$($c.req)] got=$($p.ExitCode) want=$($c.want)" }
        $stats.pkg++
    }

    # Diamond unification (subdir paths, with & without root math, clean Rune.lock)
    $dm = Join-Path $dir 'diamond'
    New-Item -ItemType Directory -Force -Path "$dm/a", "$dm/b" | Out-Null
    Set-Content "$dm/main.rn" -Encoding ascii -Value 'r4 named use[math] :u z=lit[0] mcall(0,0,z)'
    Set-Content "$dm/v129.rn" -Encoding ascii -Value 'r4 u:u lit[12] add01'
    Set-Content "$dm/v1100.rn" -Encoding ascii -Value 'r4 u:u lit[110] add01'
    Set-Content "$dm/a/Rune.toml" -Encoding ascii -Value "[package]`nname = `"a`"`nversion = `"1.0.0`"`n[dependencies]`nmath = `">=1.2.0`""
    Set-Content "$dm/b/Rune.toml" -Encoding ascii -Value "[package]`nname = `"b`"`nversion = `"1.0.0`"`n[dependencies]`nmath = `"<1.10.0`""
    foreach ($extra in @('', "math = `">=1.0.0`"`n")) {
        Set-Content "$dm/Rune.toml" -Encoding ascii -Value "[package]`nname = `"root`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`na = `"a/Rune.toml`"`nb = `"b/Rune.toml`"`n$extra[registry]`n`"math@1.2.9`" = `"v129.rn`"`n`"math@1.10.0`" = `"v1100.rn`""
        $exe = "$dm/out.exe"
        if (Test-Path $exe) { Remove-Item $exe -Force }
        $out = & $rc package "$dm/Rune.toml" -o $exe
        if ($LASTEXITCODE -or -not ($out | ConvertFrom-Json).built) { throw "diamond build fail: $out" }
        $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne 12) { throw "diamond exit got=$($p.ExitCode) want=12" }
        $frz = & $rc freeze "$dm/Rune.toml"
        if ($LASTEXITCODE -or $frz -notmatch '"versions":\{"math":"1\.2\.9"\}') { throw "diamond freeze fail: $frz" }
        $stats.pkg++
    }

    # Diamond conflict (E_RUNE_CONFLICT)
    Set-Content "$dm/a/Rune.toml" -Encoding ascii -Value "[package]`nname = `"a`"`nversion = `"1.0.0`"`n[dependencies]`nmath = `"=1.2.9`""
    Set-Content "$dm/b/Rune.toml" -Encoding ascii -Value "[package]`nname = `"b`"`nversion = `"1.0.0`"`n[dependencies]`nmath = `"=1.10.0`""
    $cOut = & $rc package "$dm/Rune.toml" -o "$dm/conf.exe"
    if ($LASTEXITCODE -eq 0 -or ($cOut | ConvertFrom-Json).err.code -ne 'E_RUNE_CONFLICT') { throw "conflict fail: $cOut" }
    $stats.reject++

    # Cycle (E_RUNE_CYCLE)
    $cy = Join-Path $dir 'cycle'
    New-Item -ItemType Directory -Force -Path "$cy/a", "$cy/b" | Out-Null
    Set-Content "$cy/main.rn" -Encoding ascii -Value 'r4 :u lit[0]'
    Set-Content "$cy/Rune.toml" -Encoding ascii -Value "[package]`nname = `"root`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`na = `"a/Rune.toml`""
    Set-Content "$cy/a/Rune.toml" -Encoding ascii -Value "[package]`nname = `"a`"`nversion = `"1.0.0`"`n[dependencies]`nb = `"../b/Rune.toml`""
    Set-Content "$cy/b/Rune.toml" -Encoding ascii -Value "[package]`nname = `"b`"`nversion = `"1.0.0`"`n[dependencies]`na = `"../a/Rune.toml`""
    $cyOut = & $rc package "$cy/Rune.toml" -o "$cy/cy.exe"
    if ($LASTEXITCODE -eq 0 -or ($cyOut | ConvertFrom-Json).err.code -ne 'E_RUNE_CYCLE') { throw "cycle fail: $cyOut" }
    $stats.reject++

    # dep/feature good / bad / ghost / no-toml
    $df = Join-Path $dir 'depfeat'
    New-Item -ItemType Directory -Force -Path "$df/a" | Out-Null
    Set-Content "$df/main.rn" -Encoding ascii -Value 'r4 :u lit[42]'
    Set-Content "$df/a/Rune.toml" -Encoding ascii -Value "[package]`nname = `"a`"`nversion = `"1.0.0`"`n[features]`nfast = []"
    Set-Content "$df/Rune.toml" -Encoding ascii -Value "[package]`nname = `"root`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`na = `"a/Rune.toml`"`n[features]`ndefault = [`"a/fast`"]"
    $dfOk = & $rc package "$df/Rune.toml" -o "$df/ok.exe"
    if ($LASTEXITCODE -or -not ($dfOk | ConvertFrom-Json).built) { throw "dep/feat good fail: $dfOk" }
    $p = Start-Process -FilePath "$df/ok.exe" -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne 42) { throw "dep/feat good exit=$($p.ExitCode)" }
    $stats.pkg++
    foreach ($badSpec in @('a/nope', 'ghost/fast')) {
        Set-Content "$df/Rune.toml" -Encoding ascii -Value "[package]`nname = `"root`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[dependencies]`na = `"a/Rune.toml`"`n[features]`ndefault = [`"$badSpec`"]"
        $bo = & $rc package "$df/Rune.toml" -o "$df/bad.exe"
        if ($LASTEXITCODE -eq 0 -or ($bo | ConvertFrom-Json).err.code -ne 'E_RUNE_FEATURE') { throw "dep/feat [$badSpec] fail: $bo" }
        $stats.reject++
    }
    Set-Content "$df/Rune.toml" -Encoding ascii -Value "[package]`nname = `"root`"`nversion = `"1.0.0`"`nentry = `"main.rn`"`n[features]`ndefault = [`"ghost/fast`"]"
    $bo2 = & $rc package "$df/Rune.toml" -o "$df/bad2.exe"
    if ($LASTEXITCODE -eq 0 -or ($bo2 | ConvertFrom-Json).err.code -ne 'E_RUNE_FEATURE') { throw "dep/feat no-toml fail: $bo2" }
    $stats.reject++

    # --- Phase 3B: tools/rune_fetch.rn & tools/rune_https.rn build (+ optional loopback HTTP & native SHA-256 test) ---
    $rfExe = Join-Path $dir 'rune_fetch.exe'
    $rfBld = & $rc build tools/rune_fetch.rn -o $rfExe --allow-cap=cli,ffi,io
    if ($LASTEXITCODE -or -not ($rfBld | ConvertFrom-Json).built) { throw "rune_fetch build fail: $rfBld" }
    $stats.run++
    $rhExe = Join-Path $dir 'rune_https.exe'
    $rhBld = & $rc build tools/rune_https.rn -o $rhExe --allow-cap=cli,ffi,io,fs.w
    if ($LASTEXITCODE -or -not ($rhBld | ConvertFrom-Json).built) { throw "rune_https build fail: $rhBld" }
    $stats.run++
    $rhOptExe = Join-Path $dir 'rune_https_opt.exe'
    $rhOptBld = & $rc build tools/rune_https.rn -o $rhOptExe --opt --allow-cap=cli,ffi,io,fs.w
    if ($LASTEXITCODE -or -not ($rhOptBld | ConvertFrom-Json).built) { throw "rune_https --opt build fail: $rhOptBld" }
    $stats.run++
    if ($WithNetwork) {
        $regRoot = Join-Path $dir 'reg_net'
        $regDir = Join-Path $regRoot 'reg'
        $cacheDir = Join-Path $regRoot 'cache'
        $natCache = Join-Path $regRoot 'cache_native'
        $pkg12 = Join-Path $regRoot 'p12'
        $pkg15 = Join-Path $regRoot 'p15'
        New-Item -ItemType Directory -Force -Path $regDir, $cacheDir, $natCache, $pkg12, $pkg15 | Out-Null
        Set-Content "$pkg12/lib.rn" -Encoding ascii -NoNewline -Value 'r4 u:u lit[12] add01'
        Set-Content "$pkg15/lib.rn" -Encoding ascii -NoNewline -Value 'r4 u:u lit[15] add01'
        & .\tools\registry.ps1 -Publish -PkgDir $pkg12 -Name demo -Version 1.2.0 -OutDir $regDir | Out-Null
        & .\tools\registry.ps1 -Publish -PkgDir $pkg15 -Name demo -Version 1.5.0 -OutDir $regDir | Out-Null
        $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
        $srvOut = Join-Path $regRoot 'srv.out'
        $srvProc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Resolve-Path '.\tools\registry.ps1').Path,'-Serve','-RegDir',$regDir,'-Port',"$port") -PassThru -WindowStyle Hidden -RedirectStandardOutput $srvOut
        try {
            for ($i = 0; $i -lt 30; $i++) {
                if ((Test-Path $srvOut) -and (Get-Content $srvOut -Raw) -match 'REGISTRY_READY') { break }
                Start-Sleep -Milliseconds 100
            }
            $f = (& .\tools\registry.ps1 -Fetch -Url "http://127.0.0.1:$port" -Name demo -Req '^1.0.0' -CacheDir $cacheDir) | ConvertFrom-Json
            if (-not $f.ok -or $f.version -ne '1.5.0') { throw "registry fetch fail: $($f | ConvertTo-Json -Compress)" }
            $fn = (& .\tools\registry.ps1 -Fetch -UseNative -NativeExe $rhExe -Url "http://127.0.0.1:$port" -Name demo -Req '^1.0.0' -CacheDir $natCache) | ConvertFrom-Json
            if (-not $fn.ok -or -not $fn.native -or $fn.version -ne '1.5.0') { throw "native registry fetch fail: $($fn | ConvertTo-Json -Compress)" }
            $rfOut = (& $rfExe $port '/pkg/demo/1.5.0/lib.rn') -join ''
            if ($LASTEXITCODE -ne 0 -or $rfOut -ne 'r4 u:u lit[15] add01') { throw "rune_fetch fail: EC=$LASTEXITCODE out='$rfOut'" }
            Set-Content "$regDir/pkg/demo/1.5.0/lib.rn" -Encoding ascii -NoNewline -Value 'r4 u:u lit[99] add01'
            $tCache = Join-Path $regRoot 'cache_tamper'
            New-Item -ItemType Directory -Force -Path $tCache | Out-Null
            $caught = ''
            try { & .\tools\registry.ps1 -Fetch -UseNative -NativeExe $rhExe -Url "http://127.0.0.1:$port" -Name demo -Req '^1.0.0' -CacheDir $tCache | Out-Null } catch { $caught = $_.Exception.Message }
            if ($caught -notmatch 'E_REGISTRY_HASH') { throw "expected native E_REGISTRY_HASH, got '$caught'" }
            if (Test-Path "$tCache/demo/1.5.0/lib.rn") { throw 'native downloader wrote tampered file!' }
            $stats.pkg += 3
        } finally {
            if ($srvProc -and -not $srvProc.HasExited) { Stop-Process -Id $srvProc.Id -Force -ErrorAction SilentlyContinue }
        }
    }

    # --- Milestone 1: MIR branch joins, multi-lifetime outlives, generic structs + safe region[nll] fields ---
    Test-Run 'm1_mir_branch_move_free.rn' @'
r4 named region[nll]
:u
z=lit[0] one=lit[1] sz=lit[8] v1=lit[42] v2=lit[99]
a=mnew(sz) msetlen(a,sz)
cond=eq(one,one)
res=cell(z)
if(cond)
  b=move(a)
  mset(b,z,v1)
  x=mget(b,z)
  store(res,x)
  mfree(b)
else
  mset(a,z,v2)
  y=mget(a,z)
  store(res,y)
  mfree(a)
end
load(res)
'@ 42 -CheckOpt -Prove -ProveKey '"branch_joins":1'

    Test-Run 'm1_mir_branch_bmut.rn' @'
r4 named region[nll]
:u
z=lit[0] one=lit[1] sz=lit[8] v1=lit[42] v2=lit[10]
a=mnew(sz) msetlen(a,sz)
cond=eq(one,one)
if(cond)
  r1=bmut(a)
  mset(r1,z,v1)
else
  r2=bmut(a)
  mset(r2,z,v2)
end
outv=mget(a,z)
mfree(a)
add(outv,z)
'@ 42 -CheckOpt -Prove -ProveKey '"branch_joins":1'

    Test-Reject 'm1_mir_post_join_uam.rn' @'
r4 named region[nll]
:u
z=lit[0] one=lit[1] sz=lit[8]
a=mnew(sz) msetlen(a,sz)
cond=eq(one,one)
if(cond)
  b=move(a)
  mfree(b)
else
  mfree(a)
end
mget(a,z)
'@ 'E_REGION_MOVED'

    Test-Reject 'm1_mir_asym_move.rn' @'
r4 named region[nll]
:u
z=lit[0] one=lit[1] sz=lit[8]
a=mnew(sz) msetlen(a,sz)
cond=eq(one,one)
if(cond)
  b=move(a)
  mfree(b)
else
  mset(a,z,one)
end
lit[0]
'@ 'E_REGION_SCOPE'

    Test-Run 'm1_life_outlives_ok.rn' @'
r4 region[nll]
life[a,b,c;a>b,b>c:c]
mmm:m bsh0
:u lit[8] lit[0] lit[42] mnew0 msetlen30 mset312 mnew0 msetlen60 mnew0 msetlen80 call0368 mget(10)1 mfree3 mfree6 mfree8 add(11)1
'@ 42 -CheckOpt -Prove -ProveKey '"lifetime_contracts":1'

    Test-Reject 'm1_life_outlives_bad.rn' @'
r4 region[nll]
life[a,b,c;a>b,b>c:a]
mmm:m bsh1 ret3 lit[0]
:u lit[0]
'@ 'E_REGION_LIFETIME'

    Test-Run 'm1_life_union_ok.rn' @'
r4 region[nll]
life[a,b:a+b]
mmb:m bsh0 bsh1 if2 ret3 end bsh1
:u lit[8] lit[0] lit[42] lit[1] eq33 mnew0 msetlen50 mset512 mnew0 msetlen80 mset811 call0584 mget(11)1 mfree5 mfree8 add(12)1
'@ 42 -CheckOpt -Prove -ProveKey '"lifetime_contracts":1'

    Test-Run 'm1_gstruct_nll_drop.rn' @'
r4 named region[nll]
gstruct[Box:T:val:T,tag:8]
drop_impl[Box:0]
m:u z=lit[0] v=mget(0,z) add(v,z)
:u
p=own_struct(Box<u32>)
v=lit[35]
t=lit[7]
sset(Box<u32>,val,p,v)
sset(Box<u32>,tag,p,t)
a=sget(Box<u32>,val,p)
b=sget(Box<u32>,tag,p)
add(a,b)
'@ 42 -CheckOpt -Prove -ProveKey '"drop_sites":1'

    Test-Run 'm1_gstruct_2param_nll.rn' @'
r4 named region[nll]
gstruct[Pair:T,U:first:T,second:U]
drop_impl[Pair:0]
m:u z=lit[0] v=mget(0,z) add(v,z)
:u
p=own_struct(Pair<u16,u64>)
v1=lit[12]
v2=lit[30]
sset(Pair<u16,u64>,first,p,v1)
sset(Pair<u16,u64>,second,p,v2)
a=sget(Pair<u16,u64>,first,p)
b=sget(Pair<u16,u64>,second,p)
add(a,b)
'@ 42 -CheckOpt -Prove -ProveKey '"drop_sites":1'

    Test-Run 'm1_struct_nll_fields.rn' @'
r4 named region[nll]
struct[Pair:x:8,y:8]
drop_impl[Pair:0]
m:u z=lit[0] v=mget(0,z) add(v,z)
:u
p=own_struct(Pair)
v1=lit[19]
v2=lit[23]
sset(Pair,x,p,v1)
sset(Pair,y,p,v2)
a=sget(Pair,x,p)
b=sget(Pair,y,p)
add(a,b)
'@ 42 -CheckOpt -Prove -ProveKey '"drop_sites":1'

    Test-Run 'm1_gstruct_nonregion.rn' @'
r4 named cap[ffi]
gstruct[Box:T:val:T,tag:8]
:u
sz=ssize(Box<u32>)
b=mnew(sz) msetlen(b,sz)
p=mptr(b)
v=lit[30] t=lit[12]
sset(Box<u32>,val,p,v)
sset(Box<u32>,tag,p,t)
a=sget(Box<u32>,val,p)
c=sget(Box<u32>,tag,p)
mfree(b)
add(a,c)
'@ 42 -CheckOpt

    Test-Reject 'm1_gstruct_bad_type.rn' @'
r4 named region[nll]
gstruct[Box:T:val:T]
:u p=own_struct(Box<nope>) lit[0]
'@ 'E_STRUCT_GENERIC'

    Test-Reject 'm1_gstruct_bad_arity.rn' @'
r4 named region[nll]
gstruct[Box:T:val:T]
:u p=own_struct(Box<u32,u64>) lit[0]
'@ 'E_STRUCT_GENERIC'

    Test-Reject 'm1_gstruct_bad_field.rn' @'
r4 named region[nll]
gstruct[Box:T:val:T]
:u p=own_struct(Box<u32>) sget(Box<u32>,missing,p)
'@ 'E_STRUCT_FIELD'

    # --- Phase 3C + M1D: Third-party Rust crate interop (itoa/semver/unicode-width/adler2 + serde_json/rayon/regex) ---
    if (!$NativeOnly) {
    foreach ($ic in @(
        @{ src='interop/crates/main.rn'; opt=$false; want=42; man='' },
        @{ src='interop/crates/buffer_demo.rn'; opt=$false; want=42; man='' },
        @{ src='interop/crates/buffer_demo.rn'; opt=$true; want=42; man='' },
        @{ src=''; opt=$false; want=42; man='interop/crates_eco/Rune.toml' },
        @{ src=''; opt=$true; want=42; man='interop/crates_eco/Rune.toml' }
    )) {
        $outDir = Join-Path $dir ("crate_$($stats.interop)")
        $cArgs = @{ Compiler = $rc; OutputDirectory = $outDir }
        if ($ic.man) { $cArgs.FromManifest = $ic.man } else { $cArgs.Source = $ic.src }
        if ($ic.opt) { $cArgs.Opt = $true }
        & .\tools\crate.ps1 @cArgs | Out-Null
        $p = Start-Process -FilePath (Join-Path $outDir 'app.exe') -WorkingDirectory $outDir -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne $ic.want) { throw "crate $($ic.src)$($ic.man) opt=$($ic.opt) exit=$($p.ExitCode) want=$($ic.want)" }
        $stats.interop++
    }
    $bindFile = Join-Path $dir 'rune_bridge_bindings.rn'
    & .\tools\crate.ps1 -EmitBindings $bindFile | Out-Null
    $bChk = & $rc check $bindFile --allow-cap=ffi
    if ($LASTEXITCODE -or -not ($bChk | ConvertFrom-Json).ok) { throw "EmitBindings check fail: $bChk" }
    $stats.interop++
    $ecoBindFile = Join-Path $dir 'rune_eco_bindings.rn'
    & .\tools\crate.ps1 -Manifest interop/crates_eco/Cargo.toml -EmitBindings $ecoBindFile | Out-Null
    $eChk = & $rc check $ecoBindFile --allow-cap=ffi
    if ($LASTEXITCODE -or -not ($eChk | ConvertFrom-Json).ok) { throw "Eco EmitBindings check fail: $eChk" }
    $stats.interop++

    }
    Write-Output ([pscustomobject]@{
        ok      = $true
        compiler = $Compiler
        run     = $stats.run
        reject  = $stats.reject
        prove   = $stats.prove
        pkg     = $stats.pkg
        interop = $stats.interop
        network = [bool]$WithNetwork
    } | ConvertTo-Json -Compress)
} finally {
    Pop-Location
}
