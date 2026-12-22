# Deterministic cache and Cargo.lock checks. No network access unless -Online is given.
param([switch]$Online,[string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir='bootstrap/out/locked_'+[guid]::NewGuid().ToString('N')
    $lock="$dir/Cargo.lock"
    $cache="$dir/cache"
    $file="$cache/sample/1.4.2/sample-1.4.2.crate"
    New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
    [IO.File]::WriteAllBytes("$pwd/$file",[byte[]](1,2,3,4))
    $hash=(Get-FileHash -LiteralPath $file).Hash.ToLowerInvariant()
    $lines=foreach ($v in '1.3.0','1.4.2','2.0.0'){
        '[[package]]'
        'name = "sample"'
        'version = "'+$v+'"'
        'source = "registry+https://github.com/rust-lang/crates.io-index"'
        'checksum = "'+$hash+'"'
        ''
    }
    Set-Content -Path $lock -Encoding ascii -Value $lines
    $args1=@{CratesIo=$true;CargoLock=$lock;CacheDir=$cache;Offline=$true;Name='sample';Req='^1.3.0'}
    function Test-Error([string]$code) {
        try { $answer=& .\tools\registry.ps1 @args1 }
        catch { if(!$_.Exception.Message.Contains($code)){throw}; return }
        throw "expected $code got $answer"
    }
    $ok=(& .\tools\registry.ps1 @args1) | ConvertFrom-Json
    if(!$ok.cached -or !$ok.locked -or $ok.version -ne '1.4.2' -or $ok.sha256 -ne $hash){throw 'cache hit failed'}
    $args1.Req='=1.3.0'
    Test-Error E_REGISTRY_OFFLINE
    $args1.Req='=9.0.0'
    Test-Error E_RUNE_VERSION
    $args1.Req='=1.4.2'
    [IO.File]::WriteAllBytes("$pwd/$file",[byte[]](1))
    Test-Error E_REGISTRY_HASH
    Add-Content -LiteralPath $lock -Encoding ascii -Value $lines
    Test-Error E_RUNE_LOCK
    $args1.Name='../sample'
    Test-Error E_RUNE_NAME
    if($Online){
        $exe="$dir/https.exe"
        & $Compiler build tools/rune_https.rn -o $exe --allow-cap=cli,ffi,io,fs.w --opt | Out-Null
        if($LASTEXITCODE){throw 'WinHTTP build failed'}
        $live=@{CratesIo=$true;UseNative=$true;NativeExe=$exe;CacheDir=$cache;Name='itoa';Req='=1.0.15'}
        $remote=(& .\tools\registry.ps1 @live) | ConvertFrom-Json
        $live.CargoLock='interop/crates/Cargo.lock'
        $live.CacheDir="$dir/locked"
        $direct=(& .\tools\registry.ps1 @live) | ConvertFrom-Json
        $hit=(& .\tools\registry.ps1 @live -Offline) | ConvertFrom-Json
        if($remote.cached -or $direct.cached -or !$hit.cached -or $direct.bytes -ne 11231 -or
            $remote.sha256 -ne $direct.sha256 -or $direct.sha256 -ne $hit.sha256){throw 'native registry mismatch'}
    }
    "PASS registry cache=1 reject=5 online=$([bool]$Online)"
} finally {Pop-Location}
