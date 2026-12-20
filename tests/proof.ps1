# Native proof regression driver. All verification takes place in runec.exe.
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $out = 'bootstrap/out/total-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force $out | Out-Null
    $count = 0
    foreach ($example in 'proof_count','proof_down','proof_pair','proof_native','proof_add') {
        $src = "examples/$example.rn"
        foreach ($cmd in 'prove','check') {
            $json = & .\runec.exe $cmd $src | ConvertFrom-Json
            $hash = (Get-FileHash -Algorithm SHA256 $src).Hash
            if ($LASTEXITCODE -or !$json.ok -or !$json.termination -or $json.source_sha256 -ne $hash -or
                $json.status -ne 'PROVED' -or $json.obligations -ne $(if ($example -eq 'proof_pair') {16} elseif ($example -eq 'proof_add') {14} else {10})) {
                throw "$cmd $example failed"
            }
            $count++
        }
        $fmt = & .\runec.exe fmt $src
        if ($LASTEXITCODE -or $fmt -notmatch 'total\[loop\]') {throw "fmt lost contract"}
        $fmt | Set-Content -Encoding ascii "$out/fmt.rn"
        $again = & .\runec.exe prove "$out/fmt.rn" | ConvertFrom-Json
        if ($LASTEXITCODE -or !$again.termination) {throw "fmt invalid"}
        $count++
    }
    foreach ($options in @('default','opt')) {
        $flags = @()
        if ($options -eq 'opt') { $flags = @('--opt') }
        $exe = "$out/constant-$options.exe"
        & .\runec.exe build examples/proof_native.rn -o $exe @flags | Out-Null
        if ($LASTEXITCODE) {throw "build $options"}
        & ".\$exe"
        if ($LASTEXITCODE -ne 40) {throw "wrong native result $LASTEXITCODE"}
        $count++
    }
    $base = (Get-Content examples/proof_count.rn -Raw).Trim()
    $sum = (Get-Content examples/proof_add.rn -Raw).Trim()
    $cases = @(
        @('SYNTAX', $base.Replace('uinv[0,c3]','uinv[0,c3]junk')),
        @('SYNTAX', $base.Replace('lit[1]','lit[1]junk')),
        @('SYNTAX', $sum.Replace('returneq[p0+p1]','returneq[p0+p1+1]')),
        @('SYNTAX', $sum.Replace('rank[p1-c4,0]','rank[p1-,0]')),
        @('OVERFLOW', $sum.Replace('ureq[0,0,18446744073709551515]','')),
        @('POST', $sum.Replace('returneq[p0+p1]','returneq[p0-p1]')),
        @('INIT', $base.Replace('cell1','cell2')),
        @('STEP', $base.Replace('lit[1]','lit[2]').Replace('total[loop]','total[loop] ureq[0,0,100]')),
        @('DECREASE', $base.Replace('store36','store34')),
        @('DECREASE', $base.Replace('rank[p0,c3]','rank[p0,0]')),
        @('RANK_NEGATIVE', $base.Replace('rank[p0,c3]','rank[c3,p0]')),
        @('POST', $base.Replace('returneq[p0]','returneq[0]')),
        @('OVERFLOW', $base.Replace('lit[1]','lit[2]')),
        @('OVERFLOW', $base.Replace('add42','sub42')),
        @('UNSUPPORTED', $base.Replace('add42','mul42')),
        @('UNSUPPORTED', $base.Replace('add42','xcall0')),
        @('UNSUPPORTED', $base.Replace('add42','brf5 add42')),
        @('UNSUPPORTED', $base.Replace('brf5','store31 brf5')),
        @('SYNTAX', ($base + ' add61')),
        @('SYNTAX', $base.Replace('lit[1]','lit[18446744073709551616]')),
        @('SYNTAX', $base.Replace('rank[p0,c3]','rank[p0,c3] rank[p0,c3]')),
        @('SYNTAX', $base.Replace('returneq[p0]','returneq[p1]')),
        @('SYNTAX', $base.Replace('rank[p0,c3]','')),
        @('SYNTAX', $base.Replace('lt40','lt40junk')),
        @('SYNTAX', $base.Replace('uinv[0,c3]','ureq[0,4,2]'))
    )
    foreach ($pair in $cases) {
        $path = "$out/rejected.rn"
        $pair[1] | Set-Content -Encoding ascii $path
        foreach ($cmd in 'check','prove','build') {
            $flags = @()
            if ($cmd -eq 'build') { $flags = @('--opt','-o',"$out/forbidden.exe") }
            $res = & .\runec.exe $cmd $path @flags | ConvertFrom-Json
            if ($LASTEXITCODE -ne 1 -or $res.ok -or $res.err.code -ne "E_TOTAL_$($pair[0])" -or
                $res.status -ne 'NOT_PROVED' -or (Test-Path "$out/forbidden.exe")) {
                throw "$cmd $($pair[1]) got $($res.err.code), expected $($pair[0])"
            }
            $count++
        }
    }
    'r4 :u lit[0]' | Set-Content -Encoding ascii "$out/empty.rn"
    $res = & .\runec.exe prove "$out/empty.rn" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 1 -or $res.err.code -ne 'E_TOTAL_CONTRACT_REQUIRED') { throw 'empty proof' }
    $count++
    foreach ($example in 'r2_clamp_verified','r4_p5_prove_loop_call') {
        $res = & .\runec.exe prove "examples/$example.rn" --allow-cap=io | ConvertFrom-Json
        if ($LASTEXITCODE -or $res.status -ne 'PROVED') { throw $example }
        $count++
    }
    $grid = (Get-Content examples/proof_grid.rn -Raw).Trim()
    $square = 'r4 total[finite] ureq[0,0,255] returneq[p0*p0] u:u mul00'
    foreach ($case in @(@($grid,221),@($square,256))) {
        $case[0] | Set-Content "$out/finite.rn" -Encoding ascii
        $hash = (Get-FileHash "$out/finite.rn").Hash
        foreach ($verb in 'check','prove') {
            $r = & .\runec.exe $verb "$out/finite.rn" | ConvertFrom-Json
            if ($LASTEXITCODE -or $r.status -ne 'PROVED' -or !$r.termination -or
                $r.method -ne 'r4-exhaustive-u64' -or $r.obligations -ne $case[1] -or
                $r.steps -lt $case[1] -or $r.source_sha256 -ne $hash) {throw "finite $verb"}
            $count++
        }
        $formatted = & .\runec.exe fmt "$out/finite.rn"
        if ($LASTEXITCODE -or $formatted -notmatch 'total\[finite\]') {throw 'lost finite contract'}
        & .\runec.exe build "$out/finite.rn" -o "$out/finite.exe" --opt | Out-Null
        if ($LASTEXITCODE) {throw 'finite build'}
        $count+=2
    }
    foreach ($case in @(
        @('POST',$grid.Replace('p0*p1','p0+p1')),
        @('POST',$grid.Replace('store5(12)','store5(11)')),
        @('SYNTAX',$grid.Replace('ureq[1,0,16]','')),
        @('SYNTAX',$grid.Replace('end load5','end add(11)2')),
        @('SYNTAX',$square.Replace('p0*p0','p0*p2')),
        @('UNSUPPORTED',$square.Replace('mul00','xcall0')),
        @('OVERFLOW',$square.Replace('0,0,255','0,4294967296,4294967296')),
        @('BUDGET',$grid.Replace('store8(14)','store89'))
    )) {
        $case[1] | Set-Content "$out/bad.rn" -Encoding ascii
        foreach ($verb in 'prove','build') {
            $opts = @()
            if ($verb -eq 'build') { $opts = @('--opt','-o',"$out/forbidden.exe") }
            $r = & .\runec.exe $verb "$out/bad.rn" @opts | ConvertFrom-Json
            if ($LASTEXITCODE -ne 1 -or $r.err.code -ne "E_TOTAL_$($case[0])" -or
                $r.status -ne 'NOT_PROVED' -or (Test-Path "$out/forbidden.exe")) {
                throw "finite $verb expected $($case[0]) got $($r.err.code)"
            }
            $count++
        }
    }
    Write-Host "PASS $count native compiler assertions"
} finally { Pop-Location }
