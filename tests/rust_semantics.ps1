param([string]$Compiler='.\runec.exe',[string]$TargetDirectory='bootstrap/out/semantics',[switch]$Fetch)
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $app=& .\tools\rust-native.ps1 -Source examples/rust_semantics.rn -TargetDirectory $TargetDirectory -Compiler $Compiler -Fetch:$Fetch
    $out=& $app.binary
    if($LASTEXITCODE -or $out -ne 'PASS chain=[81, 26, 11, 99] drops=[2, 1, 1, 2, 3] cancel=ok'){
        throw "unexpected iterator, move, or cancellation behavior $out"
    }
    $out
} finally {Pop-Location}
