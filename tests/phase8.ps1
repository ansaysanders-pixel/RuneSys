param([string]$Runec = ".\runec.exe")
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $runecPath = (Resolve-Path $Runec).Path
    $tmp = Join-Path $env:TEMP ("runesys_p8_" + $PID)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $pass = 0
    function Assert-True($cond, $msg) {
        if (-not $cond) { throw "ASSERT FAILED: $msg" }
        $script:pass++
    }

    # 1. Unified typed MIR on r1, r2, r3 (self-hosting compiler > 1 MiB) and r4 + ordered args/arg_types
    $r1f = Join-Path $tmp "m_r1.rn"
    Set-Content -Path $r1f -Value "r1 uu:u add01" -NoNewline
    $m1 = (& $runecPath mir $r1f 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $m1 -match '"args":\[0,1\]' -and $m1 -match '"arg_types":\["u","u"\]') "r1 mir ordered args"

    $m7 = (& $runecPath mir "examples\p7_project.rn" --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $m7 -match '"args":\[0,0\]' -and $m7 -match '"arg_types":\["u","u"\]') "r4 mir duplicate operand order"

    $selfMirPath = Join-Path $tmp "self_mir.json"
    & $runecPath mir "compiler\runec.RuneSys" --allow-cap=cli,fs.r,fs.w,io | Out-File -FilePath $selfMirPath -Encoding Ascii
    Assert-True ($LASTEXITCODE -eq 0 -and (Get-Item $selfMirPath).Length -gt 20000000) "r3 self-hosting compiler MIR export"

    # 2. Pointer origin tracking through mutable cells (cell/store/load)
    $cellExe = Join-Path $tmp "cell_ok.exe"
    & $runecPath build "examples\p8_cell_origin.rn" --opt -o $cellExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_cell_origin build"
    & $cellExe
    Assert-True ($LASTEXITCODE -eq 42) "p8_cell_origin run == 42"

    $cellNeg1 = Join-Path $tmp "cell_neg1.rn"
    Set-Content -Path $cellNeg1 -Value "r4 named`n:u n=lit[16] a=mnew(n) p=mptr(a) c=cell(p) mfree(a) q=load(c) prq(q)" -NoNewline
    $o = (& $runecPath check $cellNeg1 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "cell init freed -> E_MIR_INVALIDATED"

    $cellNeg2 = Join-Path $tmp "cell_neg2.rn"
    Set-Content -Path $cellNeg2 -Value "r4 named`n:u n=lit[16] z=lit[0] a=mnew(n) p=mptr(a) c=cell(z) store(c,p) mfree(a) q=load(c) prq(q)" -NoNewline
    $o = (& $runecPath check $cellNeg2 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "cell store freed -> E_MIR_INVALIDATED"

    $cellNeg3 = Join-Path $tmp "cell_neg3.rn"
    Set-Content -Path $cellNeg3 -Value "r4 named`n:u n=lit[16] z=lit[0] one=lit[1] a=mnew(n) p=mptr(a) c=cell(z) i=cell(z) loop k=load(i) ok=lt(k,one) brf(ok) q=load(c) prq(q) store(c,p) mfree(a) nk=add(k,one) store(i,nk) end z" -NoNewline
    $o = (& $runecPath check $cellNeg3 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "loop-carried cell store freed -> E_MIR_INVALIDATED"

    # 3. Associated-type propagation (blanket_item[Dst:Req:@Src])
    $projExe = Join-Path $tmp "proj.exe"
    & $runecPath build "examples\p8_projection.rn" --opt -o $projExe --allow-cap=ffi | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_projection build"
    & $projExe
    Assert-True ($LASTEXITCODE -eq 42) "p8_projection run == 42"

    $projNeg1 = Join-Path $tmp "proj_neg1.rn"
    Set-Content -Path $projNeg1 -Value "r4 named cap[ffi] rec[8]`ntrait[Source:1] trait[Map:1]`nblanket_item[Map:Source:@Source]`nblanket[Map:Source:0]`nu:u add(0,0)`nimpl[Source:0:0] item[Source:0:u]`nitem[Map:0:i]`n:u a=lit[21] tcall(Map,0,0,a)" -NoNewline
    $o = (& $runecPath build $projNeg1 -o (Join-Path $tmp "pn1.exe") --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_TRAIT_ITEM") "blanket_item conflict -> E_TRAIT_ITEM"

    $projNeg2 = Join-Path $tmp "proj_neg2.rn"
    Set-Content -Path $projNeg2 -Value "r4 named cap[ffi] rec[8]`ntrait[Source:1] trait[Map:1]`nblanket_item[Map:Source:@Source]`nblanket[Map:Source:0]`nrequire[0:Map=u]`nu:u add(0,0)`nimpl[Source:0:0]`n:u a=lit[21] tcall(Map,0,0,a)" -NoNewline
    $o = (& $runecPath build $projNeg2 -o (Join-Path $tmp "pn2.exe") --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_TRAIT_BOUND") "blanket_item missing source -> E_TRAIT_BOUND"

    $projNeg3 = Join-Path $tmp "proj_neg3.rn"
    Set-Content -Path $projNeg3 -Value "r4 named cap[ffi] rec[8]`ntrait[A:1] trait[B:1]`nblanket_item[A:B:@B]`nblanket_item[B:A:@A]`nrequire[0:A=u]`nu:u add(0,0)`nimpl[A:0:0] impl[B:0:0]`n:u a=lit[21] tcall(A,0,0,a)" -NoNewline
    $o = (& $runecPath build $projNeg3 -o (Join-Path $tmp "pn3.exe") --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_TRAIT_BOUND") "blanket_item cycle -> E_TRAIT_BOUND"

    # 4. Async timeout_on(task, budget, fallback)
    $toExe = Join-Path $tmp "timeout.exe"
    & $runecPath build "examples\p8_timeout.rn" --opt -o $toExe --allow-cap=ffi | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_timeout build"
    & $toExe
    Assert-True ($LASTEXITCODE -eq 42) "p8_timeout run == 42"

    # 5. x86-64 --opt constant folding for div/rem (including div0/rem0) + machine code check
    $divNo = Join-Path $tmp "div_no.exe"
    $divOp = Join-Path $tmp "div_op.exe"
    & $runecPath build "examples\p8_div_opt.rn" -o $divNo | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_div_opt noopt build"
    & $runecPath build "examples\p8_div_opt.rn" --opt -o $divOp | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_div_opt opt build"
    & $divNo; Assert-True ($LASTEXITCODE -eq 42) "p8_div_opt noopt run == 42"
    & $divOp; Assert-True ($LASTEXITCODE -eq 42) "p8_div_opt opt run == 42"
    $bNo = [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($divNo))
    $bOp = [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($divOp))
    Assert-True ($bNo -match "48-F7-F1") "unoptimized binary contains div rcx"
    Assert-True (-not ($bOp -match "48-F7-F1")) "optimized binary folded away all div rcx"

    # 6. Formal proof --equiv-affine with constant shr/div/rem/and/or/xor
    $affOk = (& $runecPath prove --equiv-affine "examples\p8_affine_const.rn" 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $affOk -match '"status":"PROVED"') "p8_affine_const PROVED"

    $affBad = Join-Path $tmp "aff_bad.rn"
    Set-Content -Path $affBad -Value "r4`nuu:u lit[16] lit[1] shr23 mul40 lit[100] lit[5] div67 add58 add91`nuu:u lit[8] mul20 lit[21] add34 add51" -NoNewline
    $o = (& $runecPath prove --equiv-affine $affBad 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_EQUIV_COUNTEREXAMPLE") "p8_affine_const counterexample"

    $affUnsup = Join-Path $tmp "aff_unsup.rn"
    Set-Content -Path $affUnsup -Value "r4`nuu:u lit[2] div02 add31`nuu:u lit[2] div02 add31" -NoNewline
    $o = (& $runecPath prove --equiv-affine $affUnsup 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_EQUIV_UNSUPPORTED") "non-const div rejected"

    # 7. Phase 7 smoke regressions (race, join, guard, affine, project, bare-metal x64_update)
    foreach ($ex in @(
        @{ f="examples\p7_race.rn"; cap="--allow-cap=ffi"; rc=42 },
        @{ f="examples\p7_join.rn"; cap="--allow-cap=ffi"; rc=42 },
        @{ f="examples\p7_guard.rn"; cap="--allow-cap=ffi"; rc=42 },
        @{ f="examples\p7_project.rn"; cap="--allow-cap=ffi"; rc=42 }
    )) {
        $eOut = Join-Path $tmp ([IO.Path]::GetFileNameWithoutExtension($ex.f) + ".exe")
        & $runecPath build $ex.f --opt -o $eOut $ex.cap | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "regression build $($ex.f)"
        & $eOut
        Assert-True ($LASTEXITCODE -eq $ex.rc) "regression run $($ex.f) == $($ex.rc)"
    }
    $mX64 = (& $runecPath mir "examples\x64_update.rn" 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $mX64 -match '"args":\[') "bare-metal x64_update MIR"

    Write-Host "PHASE8_PASS assertions=$pass runec=$runecPath"
    Remove-Item -Recurse -Force $tmp
} finally {
    Pop-Location
}
