# RuneSys Local/Remote HTTP & HTTPS Package Registry Tool (PowerShell 5.1)
# Modes:
#   -Publish  -PkgDir <dir> -Name <name> -Version <ver> -OutDir <regDir>
#   -Serve    -RegDir <regDir> -Port <port>
#   -Fetch    -Url <http(s)://...> -Name <name> -Req <semver> -CacheDir <dir> [-UseNative]
#   -CratesIo -Name <crate> -Req <semver> -CacheDir <dir> [-UseNative] [-CargoLock Cargo.lock] [-Offline]
[CmdletBinding()]
param(
    [switch]$Publish,
    [switch]$Serve,
    [switch]$Fetch,
    [switch]$CratesIo,
    [string]$CargoLock = '',
    [switch]$Offline,
    [switch]$UseNative,
    [string]$NativeExe = 'bootstrap/out/rune_https.exe',
    [string]$PkgDir = '',
    [string]$Name = '',
    [string]$Version = '',
    [string]$OutDir = '',
    [string]$RegDir = '',
    [int]$Port = 18080,
    [string]$Url = '',
    [string]$Req = '*',
    [string]$CacheDir = ''
)
$ErrorActionPreference = 'Stop'

function Parse-SemVer([string]$v) {
    if ($v -notmatch '^(\d+)\.(\d+)\.(\d+)$') { throw "E_RUNE_VERSION: invalid semver '$v'" }
    return [pscustomobject]@{
        Major = [long]$Matches[1]
        Minor = [long]$Matches[2]
        Patch = [long]$Matches[3]
        Key   = ([long]$Matches[1] * 1000000000000L) + ([long]$Matches[2] * 1000000L) + [long]$Matches[3]
        Text  = $v
    }
}

function Test-SemVerClause([string]$clause, $ver) {
    $c = $clause.Trim()
    if (-not $c) { return $false }
    if ($c -eq '*') { return $true }
    if ($c.StartsWith('>=')) { $r = Parse-SemVer $c.Substring(2).Trim(); return ($ver.Key -ge $r.Key) }
    if ($c.StartsWith('<=')) { $r = Parse-SemVer $c.Substring(2).Trim(); return ($ver.Key -le $r.Key) }
    if ($c.StartsWith('>'))  { $r = Parse-SemVer $c.Substring(1).Trim(); return ($ver.Key -gt $r.Key) }
    if ($c.StartsWith('<'))  { $r = Parse-SemVer $c.Substring(1).Trim(); return ($ver.Key -lt $r.Key) }
    if ($c.StartsWith('='))  { $r = Parse-SemVer $c.Substring(1).Trim(); return ($ver.Key -eq $r.Key) }
    if ($c.StartsWith('~')) {
        $r = Parse-SemVer $c.Substring(1).Trim()
        $hi = ($r.Major * 1000000000000L) + (($r.Minor + 1) * 1000000L)
        return ($ver.Key -ge $r.Key -and $ver.Key -lt $hi)
    }
    if ($c.StartsWith('^')) {
        $r = Parse-SemVer $c.Substring(1).Trim()
        if ($r.Major -gt 0)     { $hi = (($r.Major + 1) * 1000000000000L) }
        elseif ($r.Minor -gt 0) { $hi = (($r.Minor + 1) * 1000000L) }
        else                    { $hi = $r.Patch + 1 }
        return ($ver.Key -ge $r.Key -and $ver.Key -lt $hi)
    }
    $r = Parse-SemVer $c
    return ($ver.Key -eq $r.Key)
}

function Test-SemVerRange([string]$range, $ver) {
    foreach ($part in ($range -split ',')) {
        if (-not (Test-SemVerClause $part $ver)) { return $false }
    }
    return $true
}

if ($Publish) {
    if (-not $PkgDir -or -not $Name -or -not $Version -or -not $OutDir) {
        throw 'Publish requires -PkgDir, -Name, -Version, -OutDir'
    }
    [void](Parse-SemVer $Version)
    $src = (Resolve-Path -LiteralPath $PkgDir).Path
    $idxDir = Join-Path $OutDir 'index'
    $dstDir = Join-Path (Join-Path (Join-Path $OutDir 'pkg') $Name) $Version
    New-Item -ItemType Directory -Force -Path $idxDir, $dstDir | Out-Null
    $files = [ordered]@{}
    $entry = 'main.rn'
    foreach ($f in (Get-ChildItem -LiteralPath $src -File)) {
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $dstDir $f.Name) -Force
        $files[$f.Name] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($f.Name -eq 'lib.rn' -and -not (Test-Path (Join-Path $src 'main.rn'))) { $entry = 'lib.rn' }
    }
    $idxPath = Join-Path $idxDir "$Name.json"
    $versions = [ordered]@{}
    if (Test-Path -LiteralPath $idxPath) {
        $existing = (Get-Content -LiteralPath $idxPath -Raw) | ConvertFrom-Json
        foreach ($prop in $existing.versions.PSObject.Properties) {
            $versions[$prop.Name] = $prop.Value
        }
    }
    $versions[$Version] = [ordered]@{
        entry = $entry
        files = $files
    }
    $indexObj = [ordered]@{
        name     = $Name
        versions = $versions
    }
    $indexObj | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $idxPath -Encoding ascii
    Write-Output ($indexObj | ConvertTo-Json -Depth 6 -Compress)
    exit 0
}

if ($Serve) {
    if (-not $RegDir) { throw 'Serve requires -RegDir' }
    $root = (Resolve-Path -LiteralPath $RegDir).Path
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
    $listener.Start()
    Write-Host "REGISTRY_READY http://127.0.0.1:$Port/"
    try {
        while ($true) {
            $client = $listener.AcceptTcpClient()
            try {
                $stream = $client.GetStream()
                $stream.ReadTimeout = 5000
                $buf = New-Object byte[] 4096
                $read = $stream.Read($buf, 0, $buf.Length)
                if ($read -le 0) { continue }
                $reqText = [Text.Encoding]::ASCII.GetString($buf, 0, $read)
                $firstLine = ($reqText -split "`r?`n", 2)[0]
                $parts = $firstLine -split ' '
                $rawPath = if ($parts.Length -ge 2) { $parts[1] } else { '/' }
                $rel = ($rawPath -split '\?', 2)[0].TrimStart('/')
                if ($rel -match '\.\.' -or $rel -match '\\') {
                    $hdr = "HTTP/1.0 403 Forbidden`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"
                    $hb = [Text.Encoding]::ASCII.GetBytes($hdr)
                    $stream.Write($hb, 0, $hb.Length)
                    continue
                }
                $full = Join-Path $root ($rel -replace '/', '\')
                if (Test-Path -LiteralPath $full -PathType Leaf) {
                    $bytes = [IO.File]::ReadAllBytes($full)
                    $ct = if ($full.EndsWith('.json')) { 'application/json' } else { 'application/octet-stream' }
                    $hdr = "HTTP/1.0 200 OK`r`nContent-Type: $ct`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n"
                    $hb = [Text.Encoding]::ASCII.GetBytes($hdr)
                    $stream.Write($hb, 0, $hb.Length)
                    if ($bytes.Length -gt 0) { $stream.Write($bytes, 0, $bytes.Length) }
                } else {
                    $msg = [Text.Encoding]::ASCII.GetBytes('{"ok":false,"err":{"code":"E_REGISTRY_NOT_FOUND"}}')
                    $hdr = "HTTP/1.0 404 Not Found`r`nContent-Type: application/json`r`nContent-Length: $($msg.Length)`r`nConnection: close`r`n`r`n"
                    $hb = [Text.Encoding]::ASCII.GetBytes($hdr)
                    $stream.Write($hb, 0, $hb.Length)
                    $stream.Write($msg, 0, $msg.Length)
                }
                $stream.Flush()
            } finally {
                $client.Close()
            }
        }
    } finally {
        $listener.Stop()
    }
    exit 0
}

function Invoke-NativeDownload([string]$targetUrl, [string]$outFile = '-', [string]$expectedSha256 = '') {
    $exe = (Resolve-Path -LiteralPath $NativeExe).Path
    $u = [Uri]$targetUrl
    $tls = if ($u.Scheme -eq 'https') { '1' } else { '0' }
    $portVal = $u.Port
    $pathVal = $u.PathAndQuery
    $argsList = @($u.Host, "$portVal", $pathVal, $tls)
    if ($outFile -ne '-' -or $expectedSha256) { $argsList += $outFile }
    if ($expectedSha256) { $argsList += $expectedSha256 }
    $out = & $exe @argsList
    $ec = $LASTEXITCODE
    if ($ec -eq 4) { throw "E_REGISTRY_HASH: native SHA-256 mismatch for $targetUrl" }
    if ($ec -ne 0) { throw "E_REGISTRY_FETCH: native WinHTTP failed (ec=$ec) for $targetUrl" }
    return ($out -join "`n")
}

function Get-LockedCrates([string]$file,[string]$crate) {
    # Read only Cargo-generated registry records. Never follow URLs from the lockfile.
    $raw=[IO.File]::ReadAllText((Resolve-Path -LiteralPath $file).Path)
    $records=$raw -split '(?m)^\[\[package\]\]\s*$'
    $seen=@{}
    foreach($block in $records){
        $values=@{}
        foreach($line in ($block -split "`r?`n")){
            if($line -cmatch '^(name|version|source|checksum) = "([^"]+)"\s*$'){
                if($values.ContainsKey($Matches[1])){throw 'E_RUNE_LOCK: duplicate field'}
                $values[$Matches[1]]=$Matches[2]
            }
        }
        if($values.name -cne $crate -or $values.source -cne 'registry+https://github.com/rust-lang/crates.io-index'){continue}
        if($values.version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$'){continue}
        if($values.checksum -notmatch '^[0-9a-fA-F]{64}$' -or $seen.ContainsKey($values.version)){
            throw "E_RUNE_LOCK: invalid or duplicate checksum for $crate"
        }
        $seen[$values.version]=$true
        [pscustomobject]@{name=$crate;vers=$values.version;cksum=$values.checksum;yanked=$false}
    }
}

if (($Offline -or $CargoLock) -and !$CratesIo) { throw 'E_RUNE_LOCK: use -CratesIo for Cargo.lock or offline mode' }
if ($CratesIo) {
    if (-not $Name -or -not $CacheDir) { throw 'CratesIo requires -Name and -CacheDir' }
    if ($Name -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$') {throw 'E_RUNE_NAME: invalid crate name'}
    if ($Offline -and !$CargoLock) {throw 'E_RUNE_LOCK: offline lookup requires -CargoLock'}
    $lower = $Name.ToLowerInvariant()
    $idxRel = if ($lower.Length -eq 1) { "1/$lower" }
              elseif ($lower.Length -eq 2) { "2/$lower" }
              elseif ($lower.Length -eq 3) { "3/$($lower.Substring(0,1))/$lower" }
              else { "$($lower.Substring(0,2))/$($lower.Substring(2,2))/$lower" }
    $idxUrl = "https://index.crates.io/$idxRel"
    $entries = if ($CargoLock) {
        Get-LockedCrates $CargoLock $Name
    } else {
        $linesText = if ($UseNative) {
            Invoke-NativeDownload $idxUrl '-' ''
        } else {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            ([System.Net.WebClient]::new()).DownloadString($idxUrl)
        }
        foreach ($ln in ($linesText -split "`r?`n")) {
            if($ln.Trim()){ $ln | ConvertFrom-Json }
        }
    }
    $bestEntry = $null
    $bestVer = $null
    foreach ($obj in $entries) {
        if ($obj.name -ine $Name) {throw 'E_RUNE_NAME: registry returned another crate'}
        if ($obj.yanked) { continue }
        if ($obj.vers -notmatch '^\d+\.\d+\.\d+$') { continue }
        $sv = Parse-SemVer $obj.vers
        if (Test-SemVerRange $Req $sv) {
            if ($null -eq $bestEntry -or $sv.Key -gt $bestVer.Key) {
                $bestEntry = $obj
                $bestVer = $sv
            }
        }
    }
    if ($null -eq $bestEntry) { throw "E_RUNE_VERSION: no crates.io version of '$Name' matches '$Req'" }
    $verStr = $bestEntry.vers
    $expectCksum = ([string]$bestEntry.cksum).ToLowerInvariant()
    if ($expectCksum -cnotmatch '^[a-f0-9]{64}$') {throw 'E_REGISTRY_HASH: malformed checksum'}
    $dlUrl = "https://static.crates.io/crates/$Name/$Name-$verStr.crate"
    $dst = Join-Path (Join-Path $CacheDir $Name) $verStr
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    $crateFile = Join-Path $dst "$Name-$verStr.crate"
    $cached = Test-Path -LiteralPath $crateFile -PathType Leaf
    if ($cached) {
        if ((Get-FileHash -LiteralPath $crateFile -Algorithm SHA256).Hash -ne $expectCksum) {
            throw "E_REGISTRY_HASH: corrupt cached $Name@$verStr"
        }
    } elseif ($Offline) {
        throw "E_REGISTRY_OFFLINE: $Name@$verStr not cached"
    } else {
        $tempFile = "$crateFile.$([guid]::NewGuid().ToString('N')).part"
        try {
            if ($UseNative) {
                [void](Invoke-NativeDownload $dlUrl $tempFile $expectCksum)
            } else {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                ([System.Net.WebClient]::new()).DownloadFile($dlUrl,$tempFile)
            }
            if ((Get-FileHash -LiteralPath $tempFile -Algorithm SHA256).Hash -ne $expectCksum) {
                throw "E_REGISTRY_HASH: $Name@$verStr"
            }
            Move-Item -LiteralPath $tempFile -Destination $crateFile -ErrorAction Stop
        } finally {
            if(Test-Path -LiteralPath $tempFile){Remove-Item -LiteralPath $tempFile -Force}
        }
    }
    Write-Output ([ordered]@{
        ok      = $true
        source  = 'crates.io'
        cached  = $cached
        locked  = [bool]$CargoLock
        native  = [bool]$UseNative
        name    = $Name
        version = $verStr
        sha256  = $expectCksum
        file    = ($crateFile -replace '\\', '/')
        bytes   = (Get-Item -LiteralPath $crateFile).Length
    } | ConvertTo-Json -Compress)
    exit 0
}

if ($Fetch) {
    if (-not $Url -or -not $Name -or -not $CacheDir) {
        throw 'Fetch requires -Url, -Name, -CacheDir'
    }
    $base = $Url.TrimEnd('/')
    $idxJson = if ($UseNative) {
        Invoke-NativeDownload "$base/index/$Name.json" '-' ''
    } else {
        $wc = [System.Net.WebClient]::new()
        $wc.DownloadString("$base/index/$Name.json")
    }
    $idx = $idxJson | ConvertFrom-Json
    $best = $null
    $bestVer = $null
    foreach ($prop in $idx.versions.PSObject.Properties) {
        $sv = Parse-SemVer $prop.Name
        if (Test-SemVerRange $Req $sv) {
            if ($null -eq $best -or $sv.Key -gt $bestVer.Key) {
                $best = $prop.Name
                $bestVer = $sv
            }
        }
    }
    if ($null -eq $best) { throw "E_RUNE_VERSION: no version of '$Name' matches '$Req'" }
    $meta = $idx.versions.$best
    $dst = Join-Path (Join-Path $CacheDir $Name) $best
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    foreach ($fp in $meta.files.PSObject.Properties) {
        $fname = $fp.Name
        $expectHash = ([string]$fp.Value).ToLowerInvariant()
        $outFile = Join-Path $dst $fname
        if ($UseNative) {
            [void](Invoke-NativeDownload "$base/pkg/$Name/$best/$fname" $outFile $expectHash)
        } else {
            $wc = [System.Net.WebClient]::new()
            $data = $wc.DownloadData("$base/pkg/$Name/$best/$fname")
            [IO.File]::WriteAllBytes($outFile, $data)
            $actualHash = (Get-FileHash -LiteralPath $outFile -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actualHash -ne $expectHash) {
                Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
                throw "E_REGISTRY_HASH: $Name@$best/$fname expected=$expectHash actual=$actualHash"
            }
        }
    }
    $entryPath = (Join-Path $dst $meta.entry) -replace '\\', '/'
    $result = [ordered]@{
        ok       = $true
        native   = [bool]$UseNative
        name     = $Name
        version  = $best
        entry    = $entryPath
        snippet  = "`"$Name@$best`" = `"$entryPath`""
    }
    Write-Output ($result | ConvertTo-Json -Compress)
    exit 0
}

throw 'Specify one of -Publish, -Serve, -Fetch, or -CratesIo'
