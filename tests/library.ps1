param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir = 'bootstrap/out/library-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force $dir | Out-Null
    $modules = Get-ChildItem std -Filter *.rn -File
    $api = Import-Csv docs/API.csv
    foreach ($group in ($api | Group-Object module)) {
        $module = $group.Name
        $lines = Get-Content "std/$module.rn" | Where-Object { $_.Trim() -ne '' }
        $calls = Get-Content "tests/library/$module.rn" -Raw
        if ($lines.Count -ne $group.Count + 1 -or $lines[0] -notmatch '^r4(\s+(cap|ext)\[[^\]]*\])*$') {throw "API count mismatch $module"}
        $ordinal = 0
        foreach ($item in $group.Group) {
            $operand = if ($ordinal -lt 10) { "$ordinal" } else { "($ordinal)" }
            if ($item.id -ne "$ordinal" -or $item.signature -cne ($lines[$ordinal+1] -split ' ')[0] -or
                $item.test -ne "tests/library/$module.rn" -or !$calls.Contains(" mcall0$operand")) {
                throw "API mismatch or missing call $module.$($item.name)"
            }
            $ordinal++
        }
    }
    foreach ($m in $modules) {
        $result = & $Compiler check "std/$($m.Name)" --allow-cap=ffi,io,cli,fs.r,fs.w | ConvertFrom-Json
        if ($LASTEXITCODE -or !$result.ok) {throw "check $($m.Name) $($result.err.code)"}
    }
    $tests = @('tests/stdlib.rn','tests/containers.rn','tests/multi_break.rn','tests/thread.rn','examples/poly.rn')
    $tests += Get-ChildItem tests/library -Filter *.rn -File | ForEach-Object { "tests/library/$($_.Name)" }
    $count = 0
    foreach ($src in $tests) {
        foreach ($mode in 'default','opt') {
            $flags = @()
            if ($mode -eq 'opt') { $flags = @('--opt') }
            $file = [IO.Path]::GetFileNameWithoutExtension($src)
            $exe = "$dir/$file-$mode.exe"
            $caps = @()
            if ($src -in @('tests/stdlib.rn','tests/containers.rn','tests/thread.rn','examples/poly.rn') -or ((Get-Content $src -Raw) -match 'cap\[')) { $caps = @('--allow-cap=ffi,io,fs.r,fs.w') }
            $json = & $Compiler build $src -o $exe @flags @caps | ConvertFrom-Json
            if ($LASTEXITCODE -or !$json.built) { throw "$mode $src $($json.err.code)" }
            $proc = Start-Process -FilePath ".\$exe" -WindowStyle Hidden -PassThru
            if (!$proc.WaitForExit(7000)) { $proc.Kill(); throw "timeout $mode $src" }
            if ($proc.ExitCode -ne 0) {throw "$src $mode assertion $($proc.ExitCode)"}
            $count++
        }
    }
    Write-Host "PASS $($modules.Count) module checks, $($api.Count) indexed signatures and $count native executions"
} finally { Pop-Location }
