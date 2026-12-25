param([string]$Runec = ".\runec.exe")
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $runecPath = (Resolve-Path $Runec).Path
    $tmp = Join-Path $env:TEMP ("runesys_p13_" + $PID)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $pass = 0
    function Assert-True($cond, $msg) {
        if (-not $cond) { throw "ASSERT FAILED: $msg" }
        $script:pass++
    }

    # 1. Native RuneSys UI Kit + AST/MIR + Alloc + Compiler Engines (3/3 build --opt + run == 42)
    foreach ($f in @("examples\p13_ui_native.rn","examples\p13_rust_ast_alloc.rn","examples\p13_full_compiler_engines.rn")) {
        $exe = Join-Path $tmp (([IO.Path]::GetFileNameWithoutExtension($f)) + ".exe")
        & $runecPath build $f --opt --allow-cap=ffi -o $exe | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "$f build --opt"
        & $exe
        Assert-True ($LASTEXITCODE -eq 42) "$f run == 42"
    }

    # 2. Live extern "C" ABI interop with pre-built crates.io DLLs (rune_bridge.dll & rune_eco.dll)
    $bExe = Join-Path $tmp "bridge_client.exe"
    Copy-Item "build\crate-demo\rune_bridge.dll" (Join-Path $tmp "rune_bridge.dll") -Force
    & $runecPath build "interop\crates\main.rn" --opt --allow-cap=ffi -o $bExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "interop/crates/main.rn build --opt"
    & $bExe
    Assert-True ($LASTEXITCODE -eq 41) "interop/crates/main.rn live DLL run == 41"

    $eExe = Join-Path $tmp "eco_client.exe"
    Copy-Item "build\crate-eco-demo\rune_eco.dll" (Join-Path $tmp "rune_eco.dll") -Force
    & $runecPath build "interop\crates_eco\main.rn" --opt --allow-cap=ffi -o $eExe | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "interop/crates_eco/main.rn build --opt"
    & $eExe
    Assert-True ($LASTEXITCODE -eq 42) "interop/crates_eco/main.rn live DLL run == 42"

    Write-Output "PHASE13_TESTS_PASSED=$pass"
}
finally {
    Pop-Location
}
