param([string]$Runec = ".\runec.exe")
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $runecPath = (Resolve-Path $Runec).Path
    $tmp = Join-Path $env:TEMP ("runesys_p12_" + $PID)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $pass = 0
    function Assert-True($cond, $msg) {
        if (-not $cond) { throw "ASSERT FAILED: $msg" }
        $script:pass++
    }

    foreach ($m in @("std\rust_abi_mangle.rn","std\rust_libstd_core.rn","std\rust_frontend.rn","std\cargo_manifest.rn")) {
        & $runecPath check $m --allow-cap=ffi | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "check $m"
    }

    $exe = Join-Path $tmp "p12_rust_crate_pipeline.exe"
    & $runecPath build "examples\p12_rust_crate_pipeline.rn" --opt --allow-cap=ffi -o $exe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "p12_rust_crate_pipeline build --opt"
    & $exe
    Assert-True ($LASTEXITCODE -eq 42) "p12_rust_crate_pipeline run == 42"

    Write-Output "PHASE12_TESTS_PASSED=$pass"
}
finally {
    Pop-Location
}
