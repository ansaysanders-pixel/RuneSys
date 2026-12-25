param([string]$Runec = ".\runec.exe")
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $runecPath = (Resolve-Path $Runec).Path
    $tmp = Join-Path $env:TEMP ("runesys_p10_11_" + $PID)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $pass = 0
    function Assert-True($cond, $msg) {
        if (-not $cond) { throw "ASSERT FAILED: $msg" }
        $script:pass++
    }

    # 1. Phase 10 examples (4/4 build --opt + run == 42)
    $p10 = @(
        "examples\p10_orphan_coherence.rn",
        "examples\p10_worksteal_async.rn",
        "examples\p10_stdlib_compat.rn",
        "examples\p10_cargo_graph.rn"
    )
    foreach ($f in $p10) {
        $exe = Join-Path $tmp (([IO.Path]::GetFileNameWithoutExtension($f)) + ".exe")
        & $runecPath build $f --opt --allow-cap=ffi -o $exe | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "$f build --opt"
        & $exe
        Assert-True ($LASTEXITCODE -eq 42) "$f run == 42"
    }

    # 2. Phase 11 five-gap closure examples (5/5 build --opt + run == 42)
    $p11 = @(
        "examples\p11_trait_hrtb_coherence.rn",
        "examples\p11_field_alias.rn",
        "examples\p11_tokio_runtime.rn",
        "examples\p11_rust_std_align.rn",
        "examples\p11_cargo_ecosystem.rn"
    )
    foreach ($f in $p11) {
        $exe = Join-Path $tmp (([IO.Path]::GetFileNameWithoutExtension($f)) + ".exe")
        & $runecPath build $f --opt --allow-cap=ffi -o $exe | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "$f build --opt"
        & $exe
        Assert-True ($LASTEXITCODE -eq 42) "$f run == 42"
    }

    # 3. Negative static checks (Orphan, Coherence, HRTB escape, UAF)
    $negCases = @(
        @{ Name="orphan"; Code="E_TRAIT_ORPHAN"; Src="r4 named crate[app] foreign_trait[ExtTr:1] foreign_type[ExtTy] u:u lit[0] impl[ExtTr:ExtTy:0] :u lit[0]" },
        @{ Name="coherence"; Code="E_TRAIT_COHERENCE"; Src="r4 named crate[app] trait[Show:1] u:u lit[1] impl[Show:0:0] impl[Show:0:0] :u lit[0]" },
        @{ Name="hrtb_escape"; Code="E_HRTB_ESCAPE"; Src="r4 named trait[Reader:1] hrtb[for<r>Reader] :u hrtb_escape(r) lit[0]" },
        @{ Name="uaf_mir"; Code="E_MIR_INVALIDATED"; Src="r4 named cap[ffi]`n:u n=lit[16] a=mnew(n) p=mptr(a) mfree(a) prq(p)" }
    )
    foreach ($nc in $negCases) {
        $fp = Join-Path $tmp ("neg_" + $nc.Name + ".rn")
        [IO.File]::WriteAllText($fp, $nc.Src, [System.Text.ASCIIEncoding]::new())
        $o = (& $runecPath check $fp --allow-cap=ffi 2>&1) -join ""
        Assert-True ($LASTEXITCODE -eq 1 -and $o -match $nc.Code) ("neg " + $nc.Name + " -> " + $nc.Code)
    }

    # 4. Formal proof checks (E2E affine + compiler kernel)
    $e2e = (& $runecPath prove --equiv-affine-e2e "examples\p8_affine_const.rn" 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $e2e -match '"status":"PROVED"') "prove --equiv-affine-e2e PROVED"

    $vc = (& $runecPath prove --verify-compiler 2>&1) -join ""
    Assert-True ($LASTEXITCODE -eq 0 -and $vc -match '"status":"TESTED"') "prove --verify-compiler TESTED"

    # 5. Coq & HOL4 formalization project completeness
    $formalFiles = @(
        "formal\coq\_CoqProject",
        "formal\coq\Makefile",
        "formal\coq\Syntax.v",
        "formal\coq\Semantics.v",
        "formal\coq\TypeSafety.v",
        "formal\coq\X64Semantics.v",
        "formal\coq\CompilerCorrectness.v",
        "formal\coq\BootstrapFixpoint.v",
        "formal\hol4\Holmakefile",
        "formal\hol4\runesysSyntaxScript.sml",
        "formal\hol4\runesysSemScript.sml",
        "formal\hol4\runesysSoundnessScript.sml"
    )
    foreach ($ff in $formalFiles) {
        Assert-True (Test-Path $ff) "formal file exists: $ff"
    }

    Write-Output "PHASE10_11_TESTS_PASSED=$pass"
}
finally {
    Pop-Location
}
