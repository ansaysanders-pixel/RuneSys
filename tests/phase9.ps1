param([string]$Runec = ".\runec.exe")
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $runecPath = (Resolve-Path $Runec).Path
    $tmp = Join-Path $env:TEMP ("runesys_p9_" + $PID)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $pass = 0
    function Assert-True($cond, $msg) {
        if (-not $cond) { throw "ASSERT FAILED: $msg" }
        $script:pass++
    }

    # 1. Heap indirect (mwq/mrq, pwq/prq) + cross-function (call) + callback (icall) pointer origin tracking
    $heapExe = Join-Path $tmp "p9_heap.exe"
    & $runecPath build "examples\p9_heap_escape.rn" --opt --allow-cap=ffi -o $heapExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p9_heap_escape build"
    & $heapExe
    Assert-True ($LASTEXITCODE -eq 42) "p9_heap_escape run == 42"

    $cellExe = Join-Path $tmp "p8_cell.exe"
    & $runecPath build "examples\p8_cell_origin.rn" --opt --allow-cap=ffi -o $cellExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p8_cell_origin build"
    & $cellExe
    Assert-True ($LASTEXITCODE -eq 42) "p8_cell_origin run == 42"

    $n1 = Join-Path $tmp "neg1.rn"
    Set-Content -Path $n1 -NoNewline -Value "r4 named cap[ffi]`n:u n=lit[16] z=lit[0] a=mnew(n) box=mnew(n) p=mptr(a) mwq(box,z,p) mfree(a) q=mrq(box,z) prq(q)"
    $o = (& $runecPath check $n1 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "mwq/mrq UAF -> E_MIR_INVALIDATED"

    $n2 = Join-Path $tmp "neg2.rn"
    Set-Content -Path $n2 -NoNewline -Value "r4 named cap[ffi]`n:u n=lit[16] a=mnew(n) slot=mnew(n) p=mptr(a) sp=mptr(slot) pwq(sp,p) mfree(a) q=prq(sp) prq(q)"
    $o = (& $runecPath check $n2 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "pwq/prq UAF -> E_MIR_INVALIDATED"

    $n3 = Join-Path $tmp "neg3.rn"
    Set-Content -Path $n3 -NoNewline -Value "r4 named cap[ffi]`nu:u ret(0)`n:u n=lit[16] a=mnew(n) p=mptr(a) q=call(0,p) mfree(a) prq(q)"
    $o = (& $runecPath check $n3 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "call escape UAF -> E_MIR_INVALIDATED"

    $n4 = Join-Path $tmp "neg4.rn"
    Set-Content -Path $n4 -NoNewline -Value "r4 named cap[ffi]`nu:u ret(0)`n:u n=lit[16] a=mnew(n) p=mptr(a) fp=fnptr(0) q=icall(fp,p) mfree(a) prq(q)"
    $o = (& $runecPath check $n4 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_MIR_INVALIDATED") "icall callback UAF -> E_MIR_INVALIDATED"

    # 2. Universal crate-wide Trait quantification (require_all[Req:Target])
    $trExe = Join-Path $tmp "p9_trait.exe"
    & $runecPath build "examples\p9_trait_forall.rn" --opt --allow-cap=ffi -o $trExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p9_trait_forall build"
    & $trExe
    Assert-True ($LASTEXITCODE -eq 42) "p9_trait_forall run == 42"

    $tn1 = Join-Path $tmp "trait_neg1.rn"
    Set-Content -Path $tn1 -NoNewline -Value "r4 named cap[ffi] rec[8] rec[8]`ntrait[Source:1] trait[Target:1]`nrequire_all[Source:Target]`nu:u add(0,0)`nimpl[Source:0:0] impl[Target:0:0]`nimpl[Source:1:0]`n:u a=lit[21] tcall(Source,0,0,a)"
    $o = (& $runecPath check $tn1 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_TRAIT_BOUND") "require_all missing Target -> E_TRAIT_BOUND"

    $tn2 = Join-Path $tmp "trait_neg2.rn"
    Set-Content -Path $tn2 -NoNewline -Value "r4 named cap[ffi] rec[8] rec[8]`ntrait[Source:1] trait[Mid:1] trait[Out:1]`nblanket_item[Mid:Source:@Source]`nblanket_item[Out:Mid:@Mid]`nblanket[Mid:Source:0]`nblanket[Out:Mid:0]`nrequire_all[Source:Out=u]`nu:u add(0,0)`nimpl[Source:0:0] item[Source:0:u]`nimpl[Source:1:0] item[Source:1:b]`n:u a=lit[21] tcall(Out,0,0,a)"
    $o = (& $runecPath check $tn2 --allow-cap=ffi 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $o -match "E_TRAIT_BOUND") "require_all mismatched assoc type -> E_TRAIT_BOUND"

    # 3. OS-backed async runtime (Win32 timer + Event Waker + pinned task frame + OS thread + IOCP)
    $asExe = Join-Path $tmp "p9_async.exe"
    & $runecPath build "examples\p9_async_os.rn" --opt --allow-cap=ffi -o $asExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p9_async_os build"
    & $asExe
    Assert-True ($LASTEXITCODE -eq 42) "p9_async_os run == 42"

    # 4. End-to-end affine equivalence + x86-64 structural translation validation
    $e2eOk = (& $runecPath prove --equiv-affine-e2e "examples\p8_affine_const.rn" 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $e2eOk -match '"status":"PROVED"' -and $e2eOk -match '"method":"affine-basis\+x64-tv"' -and $e2eOk -match '"scope":"source-affine\+x64-structural"') "prove --equiv-affine-e2e PROVED"

    $affBad = Join-Path $tmp "aff_bad.rn"
    Set-Content -Path $affBad -NoNewline -Value "r4`nuu:u add01`nuu:u sub01"
    $e2eBad = (& $runecPath prove --equiv-affine-e2e $affBad 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 1 -and $e2eBad -match "E_EQUIV_COUNTEREXAMPLE") "prove --equiv-affine-e2e counterexample"

    Write-Output "PHASE9_TESTS_PASSED=$pass"
}
finally {
    Pop-Location
}
