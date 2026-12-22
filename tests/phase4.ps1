param([string]$CompilerPath = ".\runec.exe", [switch]$NativeOnly)
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
$tmp = Join-Path $root ("bootstrap\out\phase4_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

$passed = 0
$failed = 0
$skipped = 0

function Pass([string]$msg) { $script:passed++; Write-Host "  [PASS] $msg" }
function Fail([string]$msg) { $script:failed++; Write-Host "  [FAIL] $msg" -ForegroundColor Red }
function Skip([string]$msg) { $script:skipped++; Write-Host "  [SKIP] $msg" -ForegroundColor Yellow }

function Get-PeImports([string]$p) {
    $b = [IO.File]::ReadAllBytes($p)
    $pe = [BitConverter]::ToInt32($b, 60)
    $ns = [BitConverter]::ToUInt16($b, $pe + 6)
    $opt = [BitConverter]::ToUInt16($b, $pe + 20)
    $so = $pe + 24 + $opt
    $impRva = [BitConverter]::ToUInt32($b, $pe + 24 + 120)
    $rva2off = {
        param($rva)
        for ($k = 0; $k -lt $ns; $k++) {
            $o = $so + $k * 40
            $va = [BitConverter]::ToUInt32($b, $o + 12)
            $vs = [BitConverter]::ToUInt32($b, $o + 8)
            $rs = [BitConverter]::ToUInt32($b, $o + 16)
            $rp = [BitConverter]::ToUInt32($b, $o + 20)
            $sz = [Math]::Max($vs, $rs)
            if ($rva -ge $va -and $rva -lt ($va + $sz)) { return $rp + ($rva - $va) }
        }
        return -1
    }
    $off = & $rva2off $impRva
    $dlls = @()
    while ($off -ge 0 -and ($off + 20) -le $b.Length) {
        $nr = [BitConverter]::ToUInt32($b, $off + 12)
        if ($nr -eq 0) { break }
        $no = & $rva2off $nr
        $end = $no
        while ($b[$end] -ne 0) { $end++ }
        $dlls += [Text.Encoding]::ASCII.GetString($b, $no, $end - $no)
        $off += 20
    }
    return $dlls
}

function Run-DefOpt([string]$name, [string]$srcPath, [int]$expected, [string[]]$extraArgs = @()) {
    $dExe = Join-Path $tmp "$name.def.exe"
    $oExe = Join-Path $tmp "$name.opt.exe"
    $bo = & $CompilerPath build $srcPath -o $dExe @extraArgs 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "$name def build failed: $bo"; return }
    & $dExe; $de = $LASTEXITCODE
    $bo2 = & $CompilerPath build $srcPath --opt -o $oExe @extraArgs 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "$name opt build failed: $bo2"; return }
    & $oExe; $oe = $LASTEXITCODE
    if ($de -eq $expected -and $oe -eq $expected) { Pass "$name def=$de opt=$oe" }
    else { Fail "$name expected=$expected got def=$de opt=$oe" }
}

function Expect-Reject([string]$name, [string]$cmd, [string]$code, [string]$content, [string[]]$extraArgs = @()) {
    $fp = Join-Path $tmp "$name.rn"
    [IO.File]::WriteAllText($fp, $content, [System.Text.ASCIIEncoding]::new())
    $out = (& $CompilerPath $cmd $fp @extraArgs 2>&1) -join "`n"
    $rc = $LASTEXITCODE
    if ($rc -ne 0 -and $out -match [regex]::Escape($code)) { Pass "reject $name ($cmd -> $code)" }
    else { Fail "reject $name ($cmd) expected $code got rc=$rc out=$out" }
}

try {
    Write-Host "=== Phase 4 Verification Suite ($CompilerPath) ==="

    # --- P4-1: Type inference, HRTB, bounded GAT, orphan & coherence ---
    Run-DefOpt "p41_hrtb_gat_coherence" "examples\hrtb_gat_coherence.rn" 42 @("--allow-cap=ffi")
    $hirOut = (& $CompilerPath hir "examples\hrtb_gat_coherence.rn" --allow-cap=ffi 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and $hirOut -match '"coherence_checked"\s*:\s*true') { Pass "p41 hir coherence_checked=true" }
    else { Fail "p41 hir missing coherence_checked=true: $hirOut" }
    Expect-Reject "p41_infer_bad" "check" "E_TYPE_INFER" "r4 named gfn[same:T] TT:T ret(0) endgfn :u a=lit[1] b=lt(a,a) gcall(same,_,a,b)"
    Expect-Reject "p41_hrtb_esc" "check" "E_HRTB_ESCAPE" "r4 named trait[Reader:1] hrtb[for<r>Reader] :u hrtb_escape(r) lit[0]"
    Expect-Reject "p41_hrtb_bnd" "check" "E_HRTB_BOUND" "r4 named hrtb[for<r>NoSuchTrait] :u lit[0]"
    Expect-Reject "p41_gat_bnd" "check" "E_GAT_BOUND" "r4 named cap[ffi] rec[8] trait[Bound:1] trait[Lend:1] gat[Lend:0:T|Bound:u] :u v=gat_proj(Lend,0,u,b) lit[0]" @("--allow-cap=ffi")
    Expect-Reject "p41_gat_life" "check" "E_GAT_LIFETIME" "r4 named trait[Lend:1] gat_life[Lend:0:long>short] :u v=gat_proj_life(Lend,0,u,u,short,long) lit[0]"
    Expect-Reject "p41_orphan" "check" "E_TRAIT_ORPHAN" "r4 named crate[app] foreign_trait[ExtTr:1] foreign_type[ExtTy] u:u lit[0] impl[ExtTr:ExtTy:0] :u lit[0]"
    Expect-Reject "p41_coherence" "check" "E_TRAIT_COHERENCE" "r4 named crate[app] trait[Show:1] u:u lit[1] impl[Show:0:0] impl[Show:0:0] :u lit[0]"

    # --- P4-2: Recursive box[T] drop glue & structured catch_unwind / double panic ---
    Run-DefOpt "p42_recursive_unwind" "examples\recursive_unwind.rn" 42 @("--allow-cap=ffi")
    $uwOkFp = Join-Path $tmp "p42_uw_ok.rn"
    [IO.File]::WriteAllText($uwOkFp, "r4 named unwind[on] mu:u add(1,1) :u x=lit[21] r=catch_unwind(0,x) u=is_unwound() sub(r,u)", [System.Text.ASCIIEncoding]::new())
    Run-DefOpt "p42_uw_ok" $uwOkFp 42
    $dpFp = Join-Path $tmp "p42_panic_134.rn"
    $dpExe = Join-Path $tmp "p42_panic_134.exe"
    [IO.File]::WriteAllText($dpFp, "r4 named unwind[on] mu:u c16=lit[16] one=lit[1] msetq(0,c16,one) c=lit[7] panic(c) lit[0] :u z=lit[0] r=catch_unwind(0,z) lit[0]", [System.Text.ASCIIEncoding]::new())
    $dpErr = (& $CompilerPath build $dpFp -o $dpExe 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0) {
        & $dpExe; $pe = $LASTEXITCODE
        if ($pe -eq 134) { Pass "p42 double panic exits 134" } else { Fail "p42 panic exit expected 134 got $pe" }
    } else { Fail "p42 panic build failed: $dpErr" }

    # --- P4-3A: AVX2 vpgatherdd indirect gather + runtime-stride transform ---
    Run-DefOpt "p43a_gather_12" "examples\gather_stride_vec.rn" 78 @("--allow-cap=ffi")
    $gOptHex = [BitConverter]::ToString([IO.File]::ReadAllBytes((Join-Path $tmp "p43a_gather_12.opt.exe"))) -replace '-', ''
    if ($gOptHex.Contains('C4E26D900489')) { Pass "p43a gather_12 emits AVX2 vpgatherdd (C4E26D900489)" }
    else { Fail "p43a gather_12 missing AVX2 vpgatherdd opcode" }
    foreach ($st in @(1, 3, 5)) {
        $sf = Join-Path $tmp "p43a_stride_$st.rn"
        $ss = @"
r4 named cap[ffi] :u
z=lit[0] one=lit[1] c4=lit[4] c512=lit[512] st=lit[$st]
src=mnew(c512) msetlen(src,c512)
dst=mnew(c512) msetlen(dst,c512)
i=cell(z)
loop iv=load(i) go=lt(iv,c4) brf(go)
  off=mul(iv,st) v=add(iv,one) msetq(src,off,v)
  iv2=add(iv,one) store(i,iv2)
end
r0=stride_add_q(src,dst,c4,st)
a0=mgetq(dst,z)
o1=mul(one,st) a1=mgetq(dst,o1)
t2=lit[2] o2=mul(t2,st) a2=mgetq(dst,o2)
t3=lit[3] o3=mul(t3,st) a3=mgetq(dst,o3)
s1=add(a0,a1) s2=add(a2,a3) add(s1,s2)
"@
        [IO.File]::WriteAllText($sf, $ss, [System.Text.ASCIIEncoding]::new())
        Run-DefOpt "p43a_stride_$st" $sf 16 @("--allow-cap=ffi")
    }

    # --- P4-3B: Object-level LTO (.runeir COFF + dead elimination, def & --opt) ---
    $lm1 = Join-Path $tmp "lto_m1.rn"
    $lm2 = Join-Path $tmp "lto_m2.rn"
    $lo1 = Join-Path $tmp "lto_m1.obj"
    $lo2 = Join-Path $tmp "lto_m2.obj"
    [IO.File]::WriteAllText($lm1, "r4 named u:u lit[1] add(0,1) :u lit[20]", [System.Text.ASCIIEncoding]::new())
    [IO.File]::WriteAllText($lm2, "r4 named :u lit[42]", [System.Text.ASCIIEncoding]::new())
    $e1 = (& $CompilerPath build $lm1 --emit-obj -o $lo1 2>&1) -join "`n"
    $e2 = (& $CompilerPath build $lm2 --emit-obj -o $lo2 2>&1) -join "`n"
    $ob = [IO.File]::ReadAllBytes($lo1)
    $mach = [BitConverter]::ToUInt16($ob, 0)
    $secStr = [Text.Encoding]::ASCII.GetString($ob)
    if ($e1 -match '"runeir":true' -and $e2 -match '"runeir":true' -and $mach -eq 0x8664 -and $secStr.Contains('.runeir')) {
        Pass "p43b --emit-obj COFF 0x8664 with .runeir section"
    } else { Fail "p43b --emit-obj invalid: mach=0x$($mach.ToString('x')) e1=$e1" }
    foreach ($mode in @("def", "opt")) {
        $le = Join-Path $tmp "lto_$mode.exe"
        $lArgs = if ($mode -eq "opt") { @("lto", $lo1, $lo2, "-o", $le, "--opt") } else { @("lto", $lo1, $lo2, "-o", $le) }
        $lOut = (& $CompilerPath @lArgs 2>&1) -join "`n"
        if ($LASTEXITCODE -eq 0 -and $lOut -match '"dead_eliminated":1') {
            & $le; $lex = $LASTEXITCODE
            if ($lex -eq 42) { Pass "p43b lto ($mode) dead_eliminated=1 exit=42" }
            else { Fail "p43b lto ($mode) exit=$lex expected 42" }
        } else { Fail "p43b lto ($mode) failed: $lOut" }
    }

    # --- P4-4: Native TokenStream Procedural Macro Host ---
    Run-DefOpt "p44_proc_tokenstream" "examples\proc_tokenstream.rn" 42
    $expOut = (& $CompilerPath expand "examples\proc_tokenstream.rn" 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and $expOut -match '__hyg_\d+_x' -and $expOut -match '__hyg_\d+_y') { Pass "p44 expand emits hygienic __hyg_ bindings" }
    else { Fail "p44 expand missing hygiene mangling: $expOut" }
    Expect-Reject "p44_attr_err" "check" "E_PROC_MACRO_ERROR" "r4 named proc_attr[Guard(attr,item)] if_tok_eq(attr,FORBIDDEN) ts_compile_error(`"bad_mode`") end_if ts_quote(lit[42]) endproc_attr :u @Guard(FORBIDDEN)"
    Expect-Reject "p44_attr_err_loc" "expand" '"line":' "r4 named`nproc_attr[Guard(attr,item)]`nif_tok_eq(attr,FORBIDDEN) ts_compile_error(`"bad_mode`") end_if`nts_quote(lit[42])`nendproc_attr`n:u @Guard(FORBIDDEN)"
    Expect-Reject "p44_mac_unk" "check" "E_PROC_UNKNOWN" "r4 named :u UnknownMac!(1)"
    Expect-Reject "p44_mac_syn" "check" "E_PROC_SYNTAX" "r4 named proc_fn[M(x)] ts_quote(lit[1]) endproc_fn :u M!((1)"

    # --- P4-5: Direct Native Rust .rlib Static Linking (zero cdylib/.dll) ---
    $rustc = if (!$NativeOnly) { Get-Command rustc -ErrorAction SilentlyContinue }
    if ($rustc) {
        $rsSrc = Join-Path $tmp "rsdemo.rs"
        $rsLib = Join-Path $tmp "librsdemo.rlib"
        $rsCode = @'
#![no_std]
pub mod math {
    #[inline(never)]
    pub fn add_mix(a: u64, b: u64) -> u64 {
        let s = a.wrapping_mul(3).wrapping_add(b);
        s ^ (s >> 1)
    }
    #[inline(never)]
    pub fn sum_slice(s: &[u64]) -> u64 {
        let mut acc = 0u64;
        let mut i = 0;
        while i < s.len() {
            acc = acc.wrapping_add(s[i]);
            i += 1;
        }
        acc
    }
}
#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! { loop {} }
'@
        [IO.File]::WriteAllText($rsSrc, $rsCode, [System.Text.ASCIIEncoding]::new())
        & rustc --edition=2021 --crate-type=rlib --crate-name=rsdemo -C opt-level=2 -C panic=abort -C overflow-checks=off $rsSrc -o $rsLib 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path $rsLib)) {
            $rlPath = $rsLib -replace '\\', '/'
            $mixRn = Join-Path $tmp "p45_rlib_mix.rn"
            [IO.File]::WriteAllText($mixRn, "r4 named cap[ffi] rlib[$rlPath : rsdemo::math::add_mix : uu:u] :u a=lit[10] b=lit[12] rcall(0,a,b)", [System.Text.ASCIIEncoding]::new())
            Run-DefOpt "p45_rlib_add_mix" $mixRn 63 @("--allow-cap=ffi")
            $mixExe = Join-Path $tmp "p45_rlib_add_mix.def.exe"
            if (Test-Path $mixExe) {
                $imps = @(Get-PeImports $mixExe | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
                if ($imps.Count -eq 1 -and $imps[0] -eq 'kernel32.dll') { Pass "p45 rlib exe imports=[KERNEL32.dll] only (zero cdylib)" }
                else { Fail "p45 rlib exe unexpected imports: [$($imps -join ',')]" }
            }

            $slRn = Join-Path $tmp "p45_rlib_slice.rn"
            $slCode = @"
r4 named cap[ffi] rlib[$rlPath : rsdemo::math::sum_slice : uu:u] :u
z=lit[0] one=lit[1] two=lit[2] thr=lit[3] four=lit[4] c32=lit[32]
v0=lit[5] v1=lit[10] v2=lit[15] v3=lit[12]
buf=mnew(c32) msetlen(buf,c32)
msetq(buf,z,v0) msetq(buf,one,v1) msetq(buf,two,v2) msetq(buf,thr,v3)
p=mptr(buf)
rcall(0,p,four)
"@
            [IO.File]::WriteAllText($slRn, $slCode, [System.Text.ASCIIEncoding]::new())
            Run-DefOpt "p45_rlib_sum_slice" $slRn 42 @("--allow-cap=ffi")

            Expect-Reject "p45_rlib_missing" "check" "E_RLIB_SYMBOL" "r4 named cap[ffi] rlib[$rlPath : rsdemo::math::no_such_fn : uu:u] :u a=lit[1] rcall(0,a,a)" @("--allow-cap=ffi")
        } else { Fail "p45 rustc failed to build librsdemo.rlib" }
    } else { Skip "p45 optional Rust fixture disabled or unavailable, see native COFF fixtures in phase5.ps1" }

    # --- P4-6: Multi-Threaded Data-Race Freedom Formal Proof ---
    Run-DefOpt "p46_conc_race_free" "examples\conc_race_free.rn" 42 @("--allow-cap=ffi")
    $cpOut = (& $CompilerPath prove "examples\conc_race_free.rn" --allow-cap=ffi 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and $cpOut -match '"status":"PROVED"' -and $cpOut -match '"race_free":true' -and $cpOut -match '"source_sha256":"[0-9a-f]{64}"') {
        Pass "p46 prove race_free=true + SHA-256"
    } else { Fail "p46 prove invalid: $cpOut" }
    $cImps = @(Get-PeImports (Join-Path $tmp "p46_conc_race_free.def.exe") | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
    if ($cImps.Count -eq 1 -and $cImps[0] -eq 'kernel32.dll') { Pass "p46 conc exe imports=[KERNEL32.dll] only" }
    else { Fail "p46 conc exe unexpected imports: [$($cImps -join ',')]" }

    $raceCases = @{
        'E_RACE_USE_AFTER_SPAWN' = 'r4 named region[nll,conc] u:u lit[0] :u z=lit[0] c16=lit[16] b=mnew(c16) msetlen(b,c16) t1=spawn(0,b) v=mgetq(b,z) join(t1) v'
        'E_RACE_DATA_CONFLICT'   = 'r4 named region[nll,conc] u:u lit[0] :u z=lit[0] c16=lit[16] b=mnew(c16) msetlen(b,c16) share(b) msetq(b,z,z) z'
        'E_RACE_UNLOCKED_ACCESS' = 'r4 named region[nll,conc] :u z=lit[0] c16=lit[16] lk=mnew(c16) b=mnew(c16) msetlen(b,c16) mutex[lk,b] v=mgetq(b,z) v'
        'E_RACE_MIXED_ATOMIC'    = 'r4 named region[nll,conc] :u z=lit[0] c16=lit[16] b=mnew(c16) msetlen(b,c16) atomic_buf(b) msetq(b,z,z) z'
        'E_RACE_NOT_SEND'        = 'r4 named region[nll,conc] u:u lit[0] :u z=lit[0] c16=lit[16] b=mnew(c16) nonsend[b] t1=spawn(0,b) join(t1) z'
        'E_RACE_DEADLOCK_ORDER'  = 'r4 named region[nll,conc] :u z=lit[0] c16=lit[16] a=mnew(c16) b=mnew(c16) lock(a) lock(b) unlock(b) unlock(a) lock(b) lock(a) unlock(a) unlock(b) z'
    }
    foreach ($code in ($raceCases.Keys | Sort-Object)) {
        Expect-Reject "p46_$code" "check" $code $raceCases[$code] @("--allow-cap=ffi")
        Expect-Reject "p46_${code}_p" "prove" $code $raceCases[$code] @("--allow-cap=ffi")
    }

    # Require two machine results to agree with the independent source evaluator.
    Run-DefOpt "p47_e2e_certified" "examples\e2e_certified.rn" 42
    $tvOut = (& $CompilerPath prove --e2e "examples\e2e_certified.rn" 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and
        $tvOut -match '"status":"CHECKED"' -and
        $tvOut -match '"method":"r4-e2e-translation-validation"' -and
        $tvOut -match '"frame_patterns_checked":true' -and
        $tvOut -match '"integer_result_checked":true' -and
        $tvOut -match '"return_u64":42,' -and
        $tvOut -match '"semantic_proof":false' -and
        $tvOut -match '"x64_scan_steps":[1-9]\d*' -and
        $tvOut -match '"source_sha256":"[0-9a-f]{64}"' -and
        $tvOut -match '"binary_sha256":"[0-9a-f]{64}"' -and
        $tvOut -match '"cert_sha256":"[0-9a-f]{64}"') {
        Pass "p47 prove --e2e integer return checked + SHA-256 certificate"
    } else { Fail "p47 prove --e2e invalid: $tvOut" }
    $ftOut = (& $CompilerPath prove --e2e --tv-fault-test "examples\e2e_certified.rn" 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0 -and $ftOut -match 'E_TV_X64_MISMATCH') { Pass "p47 --tv-fault-test -> E_TV_X64_MISMATCH" }
    else { Fail "p47 --tv-fault-test expected E_TV_X64_MISMATCH got rc=$LASTEXITCODE out=$ftOut" }
    $extFp = Join-Path $tmp "p47_ext.rn"
    [IO.File]::WriteAllText($extFp, "r4 named cap[ffi] ext[kernel32.dll:GetTickCount] :u xcall(0)", [System.Text.ASCIIEncoding]::new())
    $exOut = (& $CompilerPath prove --e2e $extFp 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0 -and $exOut -match 'E_TV_UNSUPPORTED') { Pass "p47 ext[] -> E_TV_UNSUPPORTED" }
    else { Fail "p47 ext[] expected E_TV_UNSUPPORTED got rc=$LASTEXITCODE out=$exOut" }

    Write-Host ("PHASE4 SUMMARY: passed={0} failed={1} skipped={2}" -f $passed, $failed, $skipped)
    if ($failed -gt 0) { exit 1 }
} finally {
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmp
    Pop-Location
}
