# Optional Win64 integration tests. Loopback uses only a local listener.
param([switch]$Loopback,[switch]$Desktop)
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $work = 'bootstrap/out/native-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Force $work | Out-Null
    function Write-RuneSource($name,$body) {
        $path = "$work/$name.rn"
        Set-Content -LiteralPath $path -Value $body -Encoding ascii
        return $path
    }
    function Test-RuneCheck($path,$want='',$caps='io,ffi,fs.r,fs.w,cli') {
        $flags = @()
        if ($caps) { $flags = @("--allow-cap=$caps") }
        $raw = & .\runec.exe check $path @flags
        if ($want) {
            if ($LASTEXITCODE -ne 1 -or $raw -notmatch $want) {throw "check $path expected $want got $raw"}
        } elseif ($LASTEXITCODE -or !($raw | ConvertFrom-Json).ok) {throw "check $path $raw"}
    }
    function New-RuneExecutable($path,$opt=$false) {
        $flags = @()
        if ($opt) { $flags = @('--opt') }
        $out = "$work/$([IO.Path]::GetFileNameWithoutExtension($path))-$opt.exe"
        $raw = & .\runec.exe build $path -o $out --allow-cap=ffi,io @flags
        if ($LASTEXITCODE -or !($raw | ConvertFrom-Json).built) {throw "build $path $raw"}
        return ".\$out"
    }
    function Test-RuneExecutable($path,$opt=$false,$match='') {
        $exe = New-RuneExecutable $path $opt
        $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden -RedirectStandardOutput "$work/stdout.txt"
        if (!$p.WaitForExit(8000)) { $p.Kill(); throw "timeout $path" }
        if ($p.ExitCode -ne 0) { throw "$path returned $($p.ExitCode)" }
        if ($match -and (Get-Content "$work/stdout.txt" -Raw) -notmatch $match) { throw "unexpected output $path" }
    }
    foreach ($name in 'buffer','gcd') {
        $src = & .\tools\slots.ps1 "examples/$name.slots"
        Test-RuneExecutable (Write-RuneSource $name $src)
    }
    foreach ($file in (Get-ChildItem std -File -Filter *.rn)) { Test-RuneCheck "std/$($file.Name)" }
    $privateMod = Write-RuneSource 'private' 'r4 pub[0] u:u lit[1] add01 u:u lit[2] add01'
    Test-RuneCheck (Write-RuneSource 'denied' "r4 use[$privateMod] :u lit[10] mcall010") 'E_PRIVATE_FN'
    Test-RuneCheck (Write-RuneSource 'cycle' "r4 use[$work/cycle.rn] :u lit[0]") 'E_MOD_CYCLE'
    Test-RuneCheck 'examples/gui_net.rn' 'E_CAP_DENIED' ''
    $lib = Write-RuneSource 'lib' 'r4 u:u lit[3] add01'
    Test-RuneExecutable (Write-RuneSource 'link' "r4 use[$lib] u:u lit[2] mul01 :u lit[4] mcall000 call01 lit[14] sub23")
    Test-RuneExecutable 'examples/r4_p5_use_std.rn' $false 'R4_P5_USE_STD_OK'
    $wide = Write-RuneSource 'wide' ('r4 :u ' + ('lit[0] ' * 10) +
        'lit[16] mnew(10) msetlen(11)(10) lit[15] lit[73] mset(11)(13)(14) ' +
        ('lit[0] ' * 310) + 'mget(11)(13) sub(326)(14)')
    foreach ($mode in $false,$true) {
        foreach ($path in $wide,'tests/stdlib.rn','tests/containers.rn','tests/multi_break.rn') {
            Test-RuneExecutable $path $mode
        }
    }
    $verified = (Get-Content examples/proof_count.rn -Raw).Trim()
    $proof = & .\runec.exe prove examples/proof_count.rn | ConvertFrom-Json
    if ($LASTEXITCODE -or !$proof.termination) {throw 'counter proof failed'}
    $fn = 'r4 u:u ' + ($verified -split ' u:u ',2)[1]
    foreach ($n in 0,1,97) {Test-RuneExecutable (Write-RuneSource 'counter' "$fn :u lit[$n] call00 sub10")}
    foreach ($src in 'r4_winsock_ffi','r4_p5_float_ffi','r4_p6_panic_cabi') {Test-RuneExecutable "examples/$src.rn"}
    foreach ($src in 'beep','gui_net') { New-RuneExecutable "examples/$src.rn" | Out-Null }
    $prefix = 'r4 cap[ffi] ext[kernel32.dll:GetCurrentProcessId] :u lit[0] xcall0'
    Test-RuneCheck (Write-RuneSource 'limit' ($prefix + ('0' * 32)))
    Test-RuneCheck (Write-RuneSource 'too_many' ($prefix + ('0' * 33))) 'E_SYNTAX'
    Write-Host 'PASS slots, modules, link, wide slots, loop, counter, FFI'
    if ($Desktop) {
        foreach ($mode in $false,$true) { Test-RuneExecutable 'examples/gdi_probe.rn' $mode }
        Write-Host 'PASS GDI'
    }
    function ConvertTo-RuneHex([string]$value) {
        [BitConverter]::ToString([Text.Encoding]::ASCII.GetBytes($value)).Replace('-','').ToLowerInvariant()
    }
    function Test-RuneExchange($response,$expected,$opt=$false) {
        $server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
        $server.Start()
        $child = $null
        $client = $null
        try {
            $service = ConvertTo-RuneHex ("$($server.LocalEndpoint.Port)" + [char]0)
            $body = (Get-Content examples/http_get.rn -Raw).Replace((ConvertTo-RuneHex 'www.baidu.com'),(ConvertTo-RuneHex 'localhost'))
            $body = $body.Replace('bytes[383000]',"bytes[$service]").Replace('cap[ffi,io]','cap[ffi,io] ext[kernel32.dll:GetCurrentProcessId]')
            if ($body.Contains((ConvertTo-RuneHex 'www.baidu.com')) -or !$body.Contains("bytes[$service]")) {throw 'loopback source'}
            $exe = New-RuneExecutable (Write-RuneSource 'localhost' $body) $opt
            $pending = $server.AcceptTcpClientAsync()
            $child = Start-Process -FilePath $exe -WindowStyle Hidden -PassThru -RedirectStandardOutput "$work/response.txt"
            if (!$pending.Wait(6000)) {throw 'listener timeout'}
            $client = $pending.Result
            $stream = $client.GetStream()
            $stream.ReadTimeout = 5000
            $stream.WriteTimeout = 5000
            $request = ''
            while (!$request.Contains("`r`n`r`n")) {
                $byte = $stream.ReadByte()
                if ($byte -lt 0 -or $request.Length -ge 4095) {throw 'invalid request'}
                $request += [char]$byte
            }
            if (!$request.Contains("GET / HTTP/1.0`r`nHost: localhost`r`n")) {throw 'bad host'}
            $bytes = [Text.Encoding]::ASCII.GetBytes($response)
            $stream.Write($bytes,0,5)
            $stream.Write($bytes,5,$bytes.Length-5)
            $client.Close()
            if (!$child.WaitForExit(6000) -or $child.ExitCode -ne $expected) {throw "HTTP expected $expected got $($child.ExitCode)"}
            $actual = [IO.File]::ReadAllText((Resolve-Path "$work/response.txt").Path)
            if ($expected -eq 0 -and $actual -cne $response) {throw 'response mismatch'}
            if ($expected -ne 0 -and $actual) {throw 'unexpected response body'}
        } finally {
            if ($client) { $client.Dispose() }
            if ($child -and !$child.HasExited) { $child.Kill() }
            $server.Stop()
        }
    }
    if ($Loopback) {
        $local = (Get-Content examples/ping.rn -Raw).Replace((ConvertTo-RuneHex 'www.baidu.com'),(ConvertTo-RuneHex '127.0.0.1'))
        Test-RuneExecutable (Write-RuneSource 'icmp' $local)
        foreach ($mode in $false,$true) {Test-RuneExchange "HTTP/1.0 200 OK`r`nContent-Length: 7`r`n`r`nRuneSys" 0 $mode}
        Test-RuneExchange 'invalid' 6
        Test-RuneExchange ("HTTP/1.0 200 OK`r`n`r`n" + ('A' * 65536)) 5
        Write-Host 'PASS ICMP and HTTP loopback'
    }
} finally { Pop-Location }
