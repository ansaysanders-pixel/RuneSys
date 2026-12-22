param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $d='bootstrap/out/front-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    function Get-Report([string[]]$argv) {
        $raw=& $Compiler @argv
        if ($LASTEXITCODE) {throw "$argv failed $raw"}
        return ($raw | ConvertFrom-Json)
    }
    function Test-Refusal([string]$expected,[string[]]$argv) {
        $raw=& $Compiler @argv
        if (!$LASTEXITCODE -or ($raw|ConvertFrom-Json).err.code -ne $expected) {throw "expected $expected from $argv got $raw"}
        Write-Host "PASS reject $expected"
    }
    function Test-Program($cmd,$src,$expected,[string[]]$flags=@()) {
        foreach ($o in 0,1) {
            $exe="$d/$cmd-$expected-$o.exe"
            $argv=@($cmd,$src,'-o',$exe)+$flags
            if ($o) {$argv+='--opt'}
            $null=Get-Report $argv
            $start=[Diagnostics.ProcessStartInfo]::new("$pwd/$exe")
            $start.UseShellExecute=$false
            $start.CreateNoWindow=$true
            $p=[Diagnostics.Process]::Start($start)
            if (!$p.WaitForExit(5000)) {$p.Kill();throw "timeout $src"}
            if ($p.ExitCode -ne $expected) {throw "$src failed, expected $expected got $($p.ExitCode)"}
            $p.Dispose()
        }
        Write-Host "PASS $cmd $src ($expected default + opt)"
    }
    Test-Program build tests/wide_edges.rn 0 @('--allow-cap=ffi')
    Test-Program build examples/proc.rn 42
    $macro=Get-Content examples/proc.rn -Raw
    foreach($case in @(@('no,7,a,six','UNKNOWN'),@('steps,257,a,six','BUDGET'),@('steps,7,a','ARITY'))) {
        Set-Content "$d/bad.rn" ($macro -replace 'steps,7,a,six',$case[0]) -Encoding ascii
        Test-Refusal "E_PROC_$($case[1])" @('check',"$d/bad.rn")
    }
    Test-Program build examples/loans.rn 0 @('--allow-cap=ffi')
    $hir=Get-Report @('hir','examples/loans.rn','--allow-cap=ffi')
    $proof=Get-Report @('prove','examples/loans.rn','--allow-cap=ffi')
    if ($hir.hir -ne 1 -or $hir.functions[0].slots -cne 'mumumuu' -or
        $hir.functions[1].nodes[11].depth -ne 1 -or $hir.functions[1].nodes[16].callee -ne 0 -or
        $proof.status -ne 'PROVED' -or $proof.parameter_loans -ne 2 -or !$proof.nll -or
        $proof.source_sha256 -ne (Get-FileHash examples/loans.rn).Hash) {throw 'HIR or loan evidence'}
    $entry=$hir.functions[1].nodes
    if($entry[10].on_false -ne 16 -or $entry[15].jump -ne 8 -or $entry[11].loan_last_use -ne 12 -or
        $hir.functions[0].nodes[1].loan_last_use -ne 2 -or $hir.functions[0].nodes[3].loan_last_use -ne 4 -or
        ($entry[16].operands -join ',') -ne '0,3'){throw 'HIR loan intervals or loop targets'}
    $branch='r4 named :u z=lit[0] one=lit[1] c=cell(z) loop k=load(c) b=lt(k,one) brf(b) if(b) store(c,one) else store(c,z) end end load(c)'
    Set-Content "$d/branch.rn" $branch -Encoding ascii
    $flow=(Get-Report @('hir',"$d/branch.rn")).functions[0].nodes
    if($flow[6].on_false -ne 13 -or $flow[7].on_false -ne 10 -or $flow[9].jump -ne 12 -or $flow[12].jump -ne 4){throw 'nested control flow'}
    foreach($example in 'collie','gui_net'){
        $app=Get-Report @('hir',"examples/$example.rn",'--allow-cap=ffi')
        foreach($fn in $app.functions){
            $argsCount=$fn.signature.IndexOf(':')
            $outputs=@($fn.nodes|Where-Object {$null -ne $_.slot})
            if($outputs.Count+$argsCount -ne $fn.slots.Length){throw "$example fn $($fn.id) inconsistent HIR slot count"}
        }
    }
    Write-Host 'PASS HIR loan intervals, nested control flow, app slot tables'
    $linked=Get-Report @('hir','tests/opt5/lto.rn')
    if ($linked.functions.Count -ne 6 -or $linked.functions[-1].nodes[1].callee -ne 4) {throw 'linked function id'}
    Write-Host 'PASS typed HIR, linked calls, NLL proof and source hash'
    Set-Content "$d/conflict.rn" 'r4 named region[nll] m:u z=lit[0] ref=bsh(0) w=bmut(0) mset(w,z,z) mget(ref,z) :u lit[0]' -Encoding ascii
    Set-Content "$d/free.rn" 'r4 named region[nll] m:u mfree(0) lit[0] :u lit[0]' -Encoding ascii
    Test-Refusal E_REGION_BORROW @('hir',"$d/conflict.rn",'--allow-cap=ffi')
    Test-Refusal E_REGION_LIFETIME @('build',"$d/free.rn",'--allow-cap=ffi','--opt','-o',"$d/free.exe")
    Copy-Item examples/workspace/* -Destination $d
    $file="$d/Rune.toml"
    $lock=Get-Report @('freeze',$file)
    if ($lock.manifest_sha256 -ne (Get-FileHash $file).Hash -or $lock.entry_sha256 -ne (Get-FileHash "$d/main.rn").Hash) {throw 'package input hashes'}
    Test-Program locked $file 42
    Set-Content "$d/numbers.rn" 'r4 u:u lit[9] mul01' -Encoding ascii
    Test-Refusal E_RUNE_LOCK @('locked',$file,'-o',"$d/stale.exe",'--opt')
    if ((Test-Path "$d/free.exe") -or (Test-Path "$d/stale.exe")) {throw 'rejected build left a binary'}
    $after=Get-Report @('freeze',$file)
    if ($after.linked_sha256 -eq $lock.linked_sha256) {throw 'dependency change ignored'}
    Test-Program package $file 63
    Set-Content "$d/main.rn" 'r4 use[missing] :u lit[0]' -Encoding ascii
    Test-Refusal E_RUNE_DEPENDENCY @('freeze',$file)
    Add-Content $file 'numbers = "numbers.rn"' -Encoding ascii
    Test-Refusal E_RUNE_MANIFEST @('freeze',$file)
    Write-Host 'PASS frontend'
} finally { Pop-Location }
