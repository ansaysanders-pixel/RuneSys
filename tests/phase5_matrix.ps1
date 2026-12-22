param([ValidateRange(1,8)][int]$Jobs=4)
$Suites=@('library','phase7','phase7_mir','phase6','phase5','phase4','phase3','phase2','agent','frontend','native','opt5','opt5_lanes','p0_suite','p1_suite','p2_arch','proof','registry_lock','rust_parity','safety_suite','systems','wide_diff','diff_rust_std')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $logs='bootstrap/out/matrix_'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $logs | Out-Null
    $engine=(Get-Process -Id $PID).Path
    $hash=(Get-FileHash runec.exe).Hash
    Write-Host "$logs compiler=$hash"
    $failed=@()
    $pending=[Collections.Queue]::new([object[]]$Suites)
    $running=@{}
    while ($pending.Count -or $running.Count) {
        while ($pending.Count -and $running.Count -lt $Jobs) {
            $suite=$pending.Dequeue()
            $flags=@('-NoProfile','-File',"./tests/$suite.ps1")
            if ($suite -in 'phase4','rust_parity','diff_rust_std') { $flags+='-NativeOnly' }
            $running[$suite]=Start-Process -FilePath $engine -ArgumentList $flags -PassThru -WindowStyle Hidden `
                -RedirectStandardOutput "$logs/$suite.log" -RedirectStandardError "$logs/$suite.err"
        }
        foreach ($suite in @($running.Keys)) {
            $worker=$running[$suite]
            if (!$worker.HasExited) { continue }
            $worker.WaitForExit()
            $rc=$worker.ExitCode
            $worker.Dispose()
            $running.Remove($suite)
            "$suite $rc" | Add-Content -Encoding ascii "$logs/results.txt"
            if ($rc -ne 0) {
                $failed+=$suite
                Get-Content "$logs/$suite.log","$logs/$suite.err" -Tail 8
            }
            Write-Host "$suite rc=$rc"
        }
        if ($running.Count) { Start-Sleep -Milliseconds 200 }
    }
    if ((Get-FileHash runec.exe).Hash -ne $hash) { throw 'Compiler changed during regression' }
    if ($failed.Count) { throw "Failed suites $failed" }
    Write-Host "PASS $($Suites.Count) suites"
} finally { Pop-Location }
