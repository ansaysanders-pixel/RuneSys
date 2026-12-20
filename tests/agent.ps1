param([switch]$Desktop)
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir = 'bootstrap/out/agent-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force $dir | Out-Null
    foreach ($module in 'thread','desktop') {
        $lowered = & .\runec.exe fmt "tools/$module.named.rn" --allow-cap=ffi
        if ($LASTEXITCODE -or $lowered -cne (Get-Content "std/$module.rn" -Raw).Trim()) {
            throw "named source and std/$module.rn disagree"
        }
    }
    $src = "$dir/probe.rn"
    function Test-RejectedProgram($code,$want) {
        Set-Content $src $code -Encoding ascii
        foreach ($verb in 'check','build') {
            $opts = @()
            if ($verb -eq 'build') { $opts = @('--opt','-o',"$dir/rejected.exe") }
            $json = & .\runec.exe $verb $src --allow-cap=ffi @opts | ConvertFrom-Json
            if ($LASTEXITCODE -ne 1 -or $json.err.code -ne $want -or (Test-Path "$dir/rejected.exe")) {
                throw "expected $want from $verb got $($json.err.code)"
            }
        }
        return $json.err
    }
    $bad = Test-RejectedProgram 'r4 cap[ffi] ext[user32.dll:GetDC,SetPixel] :u lit[0]' 'E_FFI_EXPORT'
    if ($bad.dll -ne 'user32.dll' -or $bad.symbol -ne 'SetPixel' -or $bad.use_dll -ne 'gdi32.dll') { throw 'missing DLL hint' }
    $bad = Test-RejectedProgram 'r4 cap[ffi] ext[kernel32.dll:a,b,c,d,e,f,g,h,i,j,k,l,m] :u xcall(10) lit[0]' 'E_FFI_EXPORT'
    if ($bad.symbol -ne 'a') {throw 'wrong import'}
    'r4 cap[ffi] ext[USER32.DLL:SetPixel] :u lit[0]' | Set-Content "$dir/wrong.rn" -Encoding ascii
    Test-RejectedProgram "r4 cap[ffi] use[$dir/wrong.rn] :u lit[0]" 'E_FFI_EXPORT' | Out-Null
    Test-RejectedProgram 'r4 named :u x=lit[0] x=lit[1]' 'E_NAMED_DUPLICATE' | Out-Null
    Test-RejectedProgram 'r4 named :u x=lit[0] add(x,missing)' 'E_NAMED_UNKNOWN' | Out-Null
    Test-RejectedProgram 'r4 named :u x=lit[0] :u add(x,x)' 'E_NAMED_UNKNOWN' | Out-Null
    Test-RejectedProgram 'r4 named poly[uu] T:T ret(0) endpoly :u lit[0]' 'E_NAMED_SYNTAX' | Out-Null
    Test-RejectedProgram 'r4 named cap[ffi] own[strict] :u n=lit[8] buf=mnew(n) mfree(buf) mlen(buf)' 'E_USE_AFTER_FREE' | Out-Null
    Test-RejectedProgram 'r4 named cap[ffi] own[strict] :u n=lit[8] buf=mnew(n) mfree(buf) mfree(buf) lit[0]' 'E_DOUBLE_FREE' | Out-Null
    Test-RejectedProgram 'r4 named cap[ffi] own[strict] :u n=lit[8] buf=mnew(n) other=move(buf) mlen(buf) mfree(other) lit[0]' 'E_USE_AFTER_MOVE' | Out-Null
    Test-RejectedProgram 'r4 named cap[ffi] own[raii] :u n=lit[8] buf=mnew(n) a=bsh(buf) b=bmut(buf) lit[0]' 'E_BORROW_CONFLICT' | Out-Null
    $prefix = 'r4 :u ' + ('lit[0] ' * 300)
    $bad = Test-RejectedProgram ($prefix + 'cell0 load(300) store(300)(301) mnew0 load(302)') 'E_ARG_TYPE'
    if ($bad.next_slot -ne 304 -or $bad.visible_slots.Count -ne 304 -or
        $bad.visible_slots[300] -ne '300:c' -or $bad.visible_slots[302] -ne '302:u' -or
        $bad.visible_slots[303] -ne '303:m') {throw 'high-slot diagnostics'}
    $code = 'r4 named cap[ffi] :u ' + ('lit[0] ' * 301) + @'
zero=lit[0] one=lit[1] rows=lit[9] cols=lit[13] total=cell(zero) y=cell(zero)
loop row=load(y) more=lt(row,rows) brf(more) x=cell(zero)
loop column=load(x) on=lt(column,cols) brf(on)
prev=load(total) next=add(prev,one) store(total,next) nx=add(column,one) store(x,nx) end
ny=add(row,one) store(y,ny) end
n=lit[8] mem=mnew(n) mfree(mem) expected=lit[117] actual=load(total) sub(actual,expected)
'@
    $code | Set-Content $src -Encoding ascii
    $fmt = & .\runec.exe fmt $src --allow-cap=ffi
    if ($LASTEXITCODE -or $fmt -notmatch 'store\(' -or $fmt -match 'named') {throw 'lowering'}
    $fmt | Set-Content "$dir/lowered.rn" -Encoding ascii
    foreach ($mode in 'default','opt') {
        $opts = @()
        if ($mode -eq 'opt') { $opts = @('--opt') }
        foreach ($file in $src,"$dir/lowered.rn") {
            & .\runec.exe build $file -o "$dir/grid.exe" --allow-cap=ffi @opts | Out-Null
            if ($LASTEXITCODE) {throw 'high-slot grid'}
            $app = Start-Process ".\$dir/grid.exe" -WindowStyle Hidden -PassThru
            if (!$app.WaitForExit(4000)) {$app.Kill(); throw 'grid timeout'}
            if ($app.ExitCode) {throw "grid result $($app.ExitCode)"}
        }
    }
    Write-Host 'PASS bad imports, names, ownership, 304-slot diagnostics and 117 iterations'
    if ($Desktop) {
        $pet = (Get-Content examples/collie.rn -Raw).Replace('520075006e006500530079007300200042006f007200640065007200200043006f006c006c00690065000000','520075006e006500530079007300200043006f006c006c0069006500200054006500730074000000')
        if (!$pet.Contains('520075006e006500530079007300200043006f006c006c0069006500200054006500730074000000')) {throw 'test window title'}
        $pet.Replace('limit=lit[0]','limit=lit[18]') | Set-Content "$dir/hidden.rn" -Encoding ascii
        $pet | Set-Content "$dir/live.rn" -Encoding ascii
        & .\runec.exe build tests/collie_events.rn --allow-cap=ffi -o "$dir/events.exe" | Out-Null
        if ($LASTEXITCODE) {throw 'event harness'}
        foreach ($mode in 'default','opt') {
            $opts = @()
            if ($mode -eq 'opt') { $opts = @('--opt') }
            foreach ($kind in 'hidden','live') {
                & .\runec.exe build "$dir/$kind.rn" --allow-cap=ffi -o "$dir/$kind.exe" @opts | Out-Null
                if ($LASTEXITCODE) {throw "pet $mode $kind build"}
                $p = Start-Process ".\$dir/$kind.exe" -WindowStyle Hidden -PassThru
                try {
                    if ($kind -eq 'live') {
                        Start-Sleep -Milliseconds 1000
                        $p.Refresh()
                        if ($p.HasExited -or !$p.Responding -or $p.MainWindowTitle -ne 'RuneSys Collie Test') {throw 'window not ready'}
                        & ".\$dir/events.exe"
                        if ($LASTEXITCODE) {throw "events $mode failed $LASTEXITCODE"}
                    }
                    if (!$p.WaitForExit(8000) -or $p.ExitCode) {throw "pet $kind $mode exit $($p.ExitCode)"}
                } finally {if (!$p.HasExited) { $p.Kill() }}
            }
        }
        Write-Host 'PASS collie, pixels, color key, click, drag and close in both builds'
    }
} finally {Pop-Location}
