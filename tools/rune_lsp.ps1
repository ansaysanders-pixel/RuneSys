# Minimal stdio LSP server for RuneSys (JSON-RPC 2.0, Content-Length framing).
# Uses raw byte streams so UTF-8 Content-Length counts are exact.
param(
    [string]$Compiler = ''
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $Compiler) { $Compiler = Join-Path $repoRoot 'runec.exe' }
$apiCsvPath = Join-Path $repoRoot 'docs/API.csv'

$utf8 = [Text.UTF8Encoding]::new($false)
$inStream = [Console]::OpenStandardInput()
$outStream = [Console]::OpenStandardOutput()

$docs = @{}
$apiDocs = @{}
if (Test-Path -LiteralPath $apiCsvPath) {
    try {
        foreach ($row in (Import-Csv -LiteralPath $apiCsvPath)) {
            if ($row.name -and -not $apiDocs.ContainsKey($row.name)) {
                $apiDocs[$row.name] = "**$($row.module)** fn ``$($row.fn_id)`` — ``$($row.sig)``"
            }
        }
    } catch { }
}

$builtinDocs = @{
    'mnew'    = '`mnew(size) -> m` — Allocate zero-initialized mutable buffer'
    'msetlen' = '`msetlen(buf, len) -> u` — Set active byte length before indexing'
    'mptr'    = '`mptr(buf) -> u` — Raw address of mutable buffer'
    'sptr'    = '`sptr(slice) -> u` — Raw address of read-only byte slice'
    'mfree'   = '`mfree(buf) -> u` — Free mutable buffer'
    'bsh'     = '`bsh(owner) -> m` — Shared borrow (multiple allowed)'
    'bmut'    = '`bmut(owner) -> m` — Exclusive mutable borrow'
    'unb'     = '`unb(borrow) -> u` — End borrow explicitly (`region[checked]`)'
    'struct'  = '`struct[C|packed|align=N:Name:field:size,...]` — Named aggregate layout'
    'ssize'   = '`ssize(Name) -> u` — Byte size of struct'
    'sget'    = '`sget(Name, field, ptr) -> u` — Load struct field'
    'sset'    = '`sset(Name, field, ptr, val) -> u` — Store struct field'
    'enum'    = '`enum[Name:Var0,Var1=VAL,...]` — Discriminated enum'
    'etag'    = '`etag(Name, Var) -> u` — Enum discriminant literal'
    'const'   = '`const[NAME=EXPR]` — Compile-time integer constant (`+ - * / % << >> & | ^`, hex `0x`, refs earlier `const`)'
    'gfn'     = '`gfn[name:T|traits] ... endgfn` — Monomorphized generic function'
    'gcall'   = '`gcall(name, ty_or__, args...)` — Generic call with `_` inference'
    'let'     = '`let[name:?]=expr` — Local type inference (`u`, `b`, `m`, `x`)'
    'region'  = '`region[nll|checked|conc|unsafe]` — Ownership/borrow checking mode'
    'xcall'   = '`xcall(fn_idx, args...)` — External DLL / Rust static-link call'
    'mcall'   = '`mcall(mod_idx, fn_idx, args...)` — Cross-module call'
    'use'     = '`use[path.rn]` — Import compact `r4` module'
    'ext'     = '`ext[dll:fn0,fn1,...]` — Declare external imports (`rust:...` for static link)'
}

function Read-LspMessage {
    $hdrBytes = New-Object System.Collections.Generic.List[byte]
    $contentLength = -1
    while ($true) {
        $b = $inStream.ReadByte()
        if ($b -lt 0) { return $null }
        $hdrBytes.Add([byte]$b)
        $cnt = $hdrBytes.Count
        if ($cnt -ge 4 -and $hdrBytes[$cnt - 4] -eq 13 -and $hdrBytes[$cnt - 3] -eq 10 -and $hdrBytes[$cnt - 2] -eq 13 -and $hdrBytes[$cnt - 1] -eq 10) {
            break
        }
    }
    $hdrText = [Text.Encoding]::ASCII.GetString($hdrBytes.ToArray())
    foreach ($ln in ($hdrText -split "`r`n")) {
        if ($ln -match '^Content-Length:\s*(\d+)$') {
            $contentLength = [int]$Matches[1]
        }
    }
    if ($contentLength -lt 0) { return $null }
    $body = New-Object byte[] $contentLength
    $read = 0
    while ($read -lt $contentLength) {
        $n = $inStream.Read($body, $read, $contentLength - $read)
        if ($n -le 0) { return $null }
        $read += $n
    }
    return ($utf8.GetString($body) | ConvertFrom-Json)
}

function Send-LspMessage([hashtable]$Obj) {
    $json = $Obj | ConvertTo-Json -Depth 12 -Compress
    $bodyBytes = $utf8.GetBytes($json)
    $hdrBytes = [Text.Encoding]::ASCII.GetBytes("Content-Length: $($bodyBytes.Length)`r`n`r`n")
    $outStream.Write($hdrBytes, 0, $hdrBytes.Length)
    $outStream.Write($bodyBytes, 0, $bodyBytes.Length)
    $outStream.Flush()
}

function Offset-ToLineCol([string]$Text, [int]$Offset) {
    $ln = 0; $col = 0
    $lim = [Math]::Max(0, [Math]::Min($Offset, $Text.Length))
    for ($i = 0; $i -lt $lim; $i++) {
        if ($Text[$i] -eq "`n") { $ln++; $col = 0 }
        elseif ($Text[$i] -ne "`r") { $col++ }
    }
    return @{ line = $ln; character = $col }
}

$rustApi = @{}
$rustBind = Join-Path $repoRoot 'tools/rune-bind/target/release/rune-bind.exe'

# Nearest Rune.toml above a document that rune-bind has indexed.
function Find-RustManifest([string]$Uri) {
    $dir = Split-Path -Parent (Uri-ToPath $Uri)
    while ($dir) {
        $m = Join-Path $dir 'Rune.toml'
        if ((Test-Path -LiteralPath $m) -and (Test-Path -LiteralPath (Join-Path $dir 'target/rune-bind/complete.tsv'))) { return $m }
        $dir = Split-Path -Parent $dir
    }
    return ''
}

function Get-RustApi([string]$Uri) {
    $m = Find-RustManifest $Uri
    if (-not $m) { return @() }
    $f = Join-Path (Split-Path -Parent $m) 'target/rune-bind/complete.tsv'
    $stamp = (Get-Item -LiteralPath $f).LastWriteTimeUtc.Ticks
    if (-not $rustApi.ContainsKey($f) -or $rustApi[$f].stamp -ne $stamp) {
        $rustApi[$f] = @{ stamp = $stamp; lines = [IO.File]::ReadAllLines($f, $utf8) }
    }
    return $rustApi[$f].lines
}

function Get-RustCompletions([string]$Uri, [string]$Text, [int]$Line, [int]$Char) {
    $lines = $Text -split "`r?`n"
    if ($Line -ge $lines.Count) { return $null }
    $before = $lines[$Line].Substring(0, [Math]::Min($Char, $lines[$Line].Length))
    if ($before -notmatch 'rust\[([^\]]*)$') { return $null }
    $part = $Matches[1]
    $items = New-Object System.Collections.Generic.List[hashtable]
    foreach ($l in (Get-RustApi $Uri)) {
        $c = $l.Split("`t")
        if ($part -and $c[0].IndexOf($part, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $items.Add(@{
            label = $c[0]; kind = 3; detail = $c[2]; filterText = $c[0]
            documentation = "$($c[3])`nArguments: ($($c[1]))"
            textEdit = @{
                range = @{ start = @{ line = $Line; character = $Char - $part.Length }; end = @{ line = $Line; character = $Char } }
                newText = $c[0]
            }
        })
        if ($items.Count -ge 200) { break }
    }
    return , $items.ToArray()
}

function Get-RustHover([string]$Uri, [string]$Text, [int]$Line, [int]$Char) {
    $lines = $Text -split "`r?`n"
    if ($Line -ge $lines.Count) { return $null }
    foreach ($m in [regex]::Matches($lines[$Line], 'rust\[([^\]]+)\]')) {
        if ($Char -lt $m.Index -or $Char -gt $m.Index + $m.Length) { continue }
        foreach ($l in (Get-RustApi $Uri)) {
            $c = $l.Split("`t")
            if ($c[0] -eq $m.Groups[1].Value) { return "``$($c[2])```n`n$($c[3])`n`nArguments: ``($($c[1]))``" }
        }
    }
    return $null
}

# Offers to write Rust glue wherever rune-bind reported an API that needs it.
function Get-RustGlueActions([string]$Uri, $Diagnostics) {
    $acts = @()
    foreach ($d in @($Diagnostics)) {
        if ($d.source -ne 'rune-bind' -or [string]$d.message -notmatch 'rune-bind glue Rune\.toml "?([^"]+?)"?( --want|;|$)') { continue }
        $path = $Matches[1]
        $title = if ($env:RUNE_GLUE_AI) { "Write Rust glue for $path with AI" } else { "Create Rust glue stub for $path" }
        $acts += @{ title = $title; kind = 'quickfix'; diagnostics = @($d)
            command = @{ title = $title; command = 'rune.rustGlue'; arguments = @($Uri, $path, [int]$d.range.start.line) } }
    }
    return $acts
}

# Runs rune-bind glue for one API; RUNE_GLUE_AI, when set, names the command that writes the code.
function Invoke-RustGlue([string]$Uri, [string]$Path, [int]$Line, [string]$Text) {
    $m = Find-RustManifest $Uri
    if (-not $m) { return @{ ok = $false; text = 'Rust crates are not indexed: run rune-bind index on Rune.toml' } }
    $lines = $Text -split "`r?`n"
    $use = if ($Line -ge 0 -and $Line -lt $lines.Count) { $lines[$Line].Replace('"', "'").Trim() } else { '' }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = (& $rustBind glue $m $Path --want "Used in RuneSys as: $use" 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $ok = $LASTEXITCODE -eq 0
        if ($ok -and -not $env:RUNE_GLUE_AI) { & $rustBind glue-check $m 2>&1 | Out-Null }
    } finally { $ErrorActionPreference = $prevEap }
    return @{ ok = $ok; text = $out }
}

function Publish-Diagnostics([string]$Uri, [string]$Text) {
    if ($Text -match 'rust\[' -and (Test-Path -LiteralPath $rustBind)) {
        $m = Find-RustManifest $Uri
        $found = @()
        if ($m) {
            $tmp = Join-Path $env:TEMP ("rune_lsp_rust_" + $PID + ".rn")
            [IO.File]::WriteAllText($tmp, $Text, $utf8)
            $r = $null
            try { $r = (& $rustBind check $m $tmp) -join "`n" | ConvertFrom-Json } catch { }
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            if ($r -and $r.ok) { $Text = $r.text }
            elseif ($r) { foreach ($e in $r.errors) { $found += @{ line = [int]$e.line - 1; message = [string]$e.message } } }
        } else {
            $found += @{ line = 0; message = 'Rust crates are not indexed: run rune-bind index on Rune.toml' }
        }
        if ($found.Count -gt 0) {
            $rd = @($found | ForEach-Object { @{
                range = @{ start = @{ line = $_.line; character = 0 }; end = @{ line = $_.line; character = 200 } }
                severity = 1; source = 'rune-bind'; message = $_.message
            } })
            Send-LspMessage @{ jsonrpc = '2.0'; method = 'textDocument/publishDiagnostics'; params = @{ uri = $Uri; diagnostics = $rd } }
            return
        }
    }
    $tmp = Join-Path $env:TEMP ("rune_lsp_" + $PID + ".rn")
    [IO.File]::WriteAllText($tmp, $Text, $utf8)
    $diags = @()
    try {
        Push-Location $repoRoot
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $out = (& $Compiler check $tmp --allow-cap=ffi,io,cli,fs.r,fs.w 2>&1) -join "`n"
        $ec = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
        Pop-Location
        if ($ec -ne 0) {
            try {
                $obj = $out | ConvertFrom-Json
                if ($obj.err) {
                    $code = [string]$obj.err.code
                    $line0 = 0; $col0 = 0
                    if ($null -ne $obj.err.line -and [int]$obj.err.line -ge 1) {
                        $line0 = [int]$obj.err.line - 1
                        $col0 = if ($null -ne $obj.err.col -and [int]$obj.err.col -ge 1) { [int]$obj.err.col - 1 } else { 0 }
                    } elseif ($null -ne $obj.err.source_offset) {
                        $lc = Offset-ToLineCol $Text ([int]$obj.err.source_offset)
                        $line0 = $lc.line; $col0 = $lc.character
                    } elseif ($null -ne $obj.err.offset) {
                        $lc = Offset-ToLineCol $Text ([int]$obj.err.offset)
                        $line0 = $lc.line; $col0 = $lc.character
                    }
                    $diags += @{
                        range = @{
                            start = @{ line = $line0; character = $col0 }
                            end   = @{ line = $line0; character = ($col0 + 1) }
                        }
                        severity = 1
                        code = $code
                        source = 'runec'
                        message = "RuneSys check error: $code"
                    }
                }
            } catch {
                $diags += @{
                    range = @{
                        start = @{ line = 0; character = 0 }
                        end   = @{ line = 0; character = 1 }
                    }
                    severity = 1
                    source = 'runec'
                    message = $out.Trim()
                }
            }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    Send-LspMessage @{
        jsonrpc = '2.0'
        method  = 'textDocument/publishDiagnostics'
        params  = @{
            uri = $Uri
            diagnostics = @($diags)
        }
    }
}

function Get-WordAt([string]$Text, [int]$Line, [int]$Char) {
    $lines = $Text -split "`r?`n"
    if ($Line -lt 0 -or $Line -ge $lines.Count) { return '' }
    $ln = $lines[$Line]
    if (-not $ln) { return '' }
    $idx = [Math]::Max(0, [Math]::Min($Char, $ln.Length - 1))
    $s = $idx; $e = $idx
    while ($s -gt 0 -and $ln[$s - 1] -match '[A-Za-z0-9_]') { $s-- }
    while ($e -lt $ln.Length -and $ln[$e] -match '[A-Za-z0-9_]') { $e++ }
    if ($e -le $s) { return '' }
    return $ln.Substring($s, $e - $s)
}

function Get-DocumentSymbols([string]$Text) {
    $syms = @()
    $lines = $Text -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $ln = $lines[$i]
        foreach ($m in [regex]::Matches($ln, '\b(struct|enum|const|gfn|poly)\[(?:C:|packed:|align=\d+:)?([A-Za-z0-9_]+)')) {
            $kindWord = $m.Groups[1].Value
            $name = $m.Groups[2].Value
            $kindNum = switch ($kindWord) { 'struct' { 23 } 'enum' { 10 } 'const' { 14 } default { 12 } }
            $col = $m.Index
            $endCol = $col + $m.Length
            $syms += @{
                name = "$kindWord $name"
                kind = $kindNum
                range = @{ start = @{ line = $i; character = $col }; end = @{ line = $i; character = $endCol } }
                selectionRange = @{ start = @{ line = $i; character = $col }; end = @{ line = $i; character = $endCol } }
            }
        }
        if ($ln -match '^\s*([ubxmc]*:[ubxmc])\b') {
            $sig = $Matches[1]
            $syms += @{
                name = "fn $sig"
                kind = 12
                range = @{ start = @{ line = $i; character = 0 }; end = @{ line = $i; character = $ln.Length } }
                selectionRange = @{ start = @{ line = $i; character = 0 }; end = @{ line = $i; character = $ln.Length } }
            }
        }
    }
    return @($syms)
}

$reservedKeywords = @('r4','named','lit','bytes','struct','enum','const','type','loop','brf','if','else','end','ret','call','mcall','xcall','use','ext','cap','region','gfn','endgfn','gcall','poly','endpoly')

function Get-PrefixAt([string]$Text, [int]$Line, [int]$Char) {
    $lines = $Text -split "`r?`n"
    if ($Line -lt 0 -or $Line -ge $lines.Count) { return '' }
    $ln = $lines[$Line]
    if (-not $ln) { return '' }
    $end = [Math]::Max(0, [Math]::Min($Char, $ln.Length))
    $s = $end
    while ($s -gt 0 -and $ln[$s - 1] -match '[A-Za-z0-9_]') { $s-- }
    if ($end -le $s) { return '' }
    return $ln.Substring($s, $end - $s)
}

function Get-Completions([string]$Text, [int]$Line, [int]$Char) {
    $prefix = Get-PrefixAt $Text $Line $Char
    $items = New-Object System.Collections.Generic.List[hashtable]
    $seen = @{}
    $addItem = {
        param([string]$Label, [int]$Kind, [string]$Detail)
        if ($items.Count -ge 80) { return }
        if ($seen.ContainsKey($Label)) { return }
        if ($prefix -and -not $Label.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return }
        $seen[$Label] = $true
        $items.Add(@{ label = $Label; kind = $Kind; detail = $Detail })
    }
    foreach ($k in $builtinDocs.Keys) {
        & $addItem $k 14 'RuneSys builtin/keyword'
    }
    foreach ($m in [regex]::Matches($Text, '\b(struct|enum|const|gfn|poly)\[(?:C:|packed:|align=\d+:)?([A-Za-z0-9_]+)')) {
        $kw = $m.Groups[1].Value
        $nm = $m.Groups[2].Value
        $kn = switch ($kw) { 'struct' { 22 } 'enum' { 13 } 'const' { 21 } default { 3 } }
        & $addItem $nm $kn "$kw (local)"
    }
    foreach ($m in [regex]::Matches($Text, '(?:^|[\s])let\[([A-Za-z_][A-Za-z0-9_]*):')) {
        & $addItem $m.Groups[1].Value 6 'local let binding'
    }
    foreach ($m in [regex]::Matches($Text, '(?:^|[\s])([A-Za-z_][A-Za-z0-9_]*)=')) {
        $nm = $m.Groups[1].Value
        if ($reservedKeywords -notcontains $nm) {
            & $addItem $nm 6 'local variable'
        }
    }
    foreach ($k in $apiDocs.Keys) {
        if ($items.Count -ge 80) { break }
        & $addItem $k 3 $apiDocs[$k]
    }
    return @($items.ToArray())
}

function Find-Definition([string]$Uri, [string]$Text, [string]$Word) {
    if (-not $Word) { return $null }
    $esc = [regex]::Escape($Word)
    $lines = $Text -split "`r?`n"
    $patterns = @(
        "\bstruct\[(?:C:|packed:|align=\d+:)?($esc)(?=[:\]])",
        "\benum\[($esc)(?=[:\]])",
        "\bconst\[($esc)(?==)",
        "\bgfn\[($esc)(?=[:\]])",
        "\blet\[($esc)(?=:)",
        "(?:^|\s)($esc)(?==)"
    )
    foreach ($pat in $patterns) {
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $m = [regex]::Match($lines[$i], $pat)
            if ($m.Success) {
                $col = $m.Groups[1].Index
                return @{
                    uri = $Uri
                    range = @{
                        start = @{ line = $i; character = $col }
                        end   = @{ line = $i; character = ($col + $Word.Length) }
                    }
                }
            }
        }
    }
    return $null
}

function Find-References([string]$Uri, [string]$Text, [string]$Word) {
    if (-not $Word) { return @() }
    $esc = [regex]::Escape($Word)
    $lines = $Text -split "`r?`n"
    $locs = New-Object System.Collections.Generic.List[hashtable]
    for ($i = 0; $i -lt $lines.Count; $i++) {
        foreach ($m in [regex]::Matches($lines[$i], "\b$esc\b")) {
            $locs.Add(@{
                uri = $Uri
                range = @{
                    start = @{ line = $i; character = $m.Index }
                    end   = @{ line = $i; character = ($m.Index + $Word.Length) }
                }
            })
        }
    }
    return @($locs.ToArray())
}

function Build-RenameEdit([string]$Uri, [string]$Text, [string]$Word, [string]$NewName) {
    if (-not $Word -or -not $NewName -or ($NewName -notmatch '^[A-Za-z_][A-Za-z0-9_]*$')) {
        return @{ error = @{ code = -32602; message = 'Invalid identifier for rename' } }
    }
    if ($reservedKeywords -contains $Word) {
        return @{ error = @{ code = -32602; message = "Cannot rename reserved keyword '$Word'" } }
    }
    if ($reservedKeywords -contains $NewName) {
        return @{ error = @{ code = -32602; message = "Cannot rename to reserved keyword '$NewName'" } }
    }
    $refs = Find-References $Uri $Text $Word
    $edits = @()
    foreach ($r in $refs) {
        $edits += @{ range = $r.range; newText = $NewName }
    }
    return @{ changes = @{ $Uri = @($edits) } }
}

function Uri-ToPath([string]$Uri) {
    if (-not $Uri) { return '' }
    try {
        if ($Uri.StartsWith('file://', [StringComparison]::OrdinalIgnoreCase)) {
            $u = [Uri]::new($Uri)
            return $u.LocalPath
        }
    } catch { }
    return $Uri
}

function Path-ToUri([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    return ([Uri]::new($full)).AbsoluteUri
}

function Get-WorkspaceFiles([string]$Root) {
    $files = New-Object System.Collections.Generic.List[string]
    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return @() }
    try {
        foreach ($f in (Get-ChildItem -LiteralPath $Root -Filter '*.rn' -Recurse -File -ErrorAction SilentlyContinue)) {
            if ($files.Count -ge 200) { break }
            $fp = $f.FullName
            if ($fp -match '[\\/](build|bootstrap[\\/]out|target|\.git)[\\/]') { continue }
            $files.Add($fp)
        }
    } catch { }
    return @($files.ToArray())
}

function Scan-WorkspaceSymbols([string]$Root, [string]$Query) {
    $out = New-Object System.Collections.Generic.List[hashtable]
    $q = if ($null -ne $Query) { $Query.Trim() } else { '' }
    $seen = @{}
    $addFromText = {
        param([string]$DocUri, [string]$DocText)
        $lines = $DocText -split "`r?`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            foreach ($m in [regex]::Matches($lines[$i], '\b(struct|enum|const|gfn|poly)\[(?:C:|packed:|align=\d+:)?([A-Za-z0-9_]+)')) {
                $kw = $m.Groups[1].Value
                $nm = $m.Groups[2].Value
                if ($q -and ($nm.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0)) { continue }
                $key = "$DocUri|$i|$nm"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                $kn = switch ($kw) { 'struct' { 23 } 'enum' { 10 } 'const' { 14 } default { 12 } }
                $out.Add(@{
                    name = $nm
                    kind = $kn
                    containerName = $kw
                    location = @{
                        uri = $DocUri
                        range = @{
                            start = @{ line = $i; character = $m.Index }
                            end   = @{ line = $i; character = ($m.Index + $m.Length) }
                        }
                    }
                })
            }
        }
    }
    foreach ($k in $docs.Keys) { & $addFromText $k $docs[$k] }
    foreach ($fp in (Get-WorkspaceFiles $Root)) {
        $fUri = Path-ToUri $fp
        if ($docs.ContainsKey($fUri)) { continue }
        try {
            $txt = [IO.File]::ReadAllText($fp)
            & $addFromText $fUri $txt
        } catch { }
    }
    return @($out.ToArray())
}

function Find-UseTargetAt([string]$Text, [int]$Line, [int]$Char, [string]$DocUri, [string]$Root) {
    $lines = $Text -split "`r?`n"
    if ($Line -lt 0 -or $Line -ge $lines.Count) { return $null }
    $ln = $lines[$Line]
    foreach ($m in [regex]::Matches($ln, '\buse\[([^\]]+)\]')) {
        if ($Char -ge $m.Index -and $Char -le ($m.Index + $m.Length)) {
            $rel = $m.Groups[1].Value.Trim()
            $candidates = @()
            if ([IO.Path]::IsPathRooted($rel)) { $candidates += $rel }
            else {
                $docPath = Uri-ToPath $DocUri
                if ($docPath -and (Test-Path -LiteralPath (Split-Path -Parent $docPath))) {
                    $candidates += (Join-Path (Split-Path -Parent $docPath) $rel)
                }
                if ($Root) { $candidates += (Join-Path $Root $rel) }
                $candidates += (Join-Path $repoRoot $rel)
            }
            foreach ($cand in $candidates) {
                if (Test-Path -LiteralPath $cand) {
                    return @{
                        uri = (Path-ToUri $cand)
                        range = @{
                            start = @{ line = 0; character = 0 }
                            end   = @{ line = 0; character = 0 }
                        }
                    }
                }
            }
        }
    }
    return $null
}

function Get-SignatureHelp([string]$Text, [int]$Line, [int]$Char) {
    $lines = $Text -split "`r?`n"
    if ($Line -lt 0 -or $Line -ge $lines.Count) { return $null }
    $ln = $lines[$Line]
    $upto = $ln.Substring(0, [Math]::Max(0, [Math]::Min($Char, $ln.Length)))
    $depth = 0
    $openIdx = -1
    $commas = 0
    for ($i = $upto.Length - 1; $i -ge 0; $i--) {
        $ch = $upto[$i]
        if ($ch -eq ')') { $depth++ }
        elseif ($ch -eq '(') {
            if ($depth -eq 0) { $openIdx = $i; break }
            $depth--
        } elseif ($ch -eq ',' -and $depth -eq 0) {
            $commas++
        }
    }
    if ($openIdx -le 0) { return $null }
    $ns = $openIdx
    while ($ns -gt 0 -and $upto[$ns - 1] -match '[A-Za-z0-9_]') { $ns-- }
    $callee = $upto.Substring($ns, $openIdx - $ns)
    if (-not $callee) { return $null }
    $label = ''
    if ($builtinDocs.ContainsKey($callee)) {
        $label = $builtinDocs[$callee] -replace '`', ''
    } elseif ($apiDocs.ContainsKey($callee)) {
        $label = $apiDocs[$callee] -replace '\*\*|`', ''
    } elseif ($Text -match "\bgfn\[$([regex]::Escape($callee)):([^\]]+)\]") {
        $label = "gfn[$callee`:$($Matches[1])]"
    }
    if (-not $label) { return $null }
    return @{
        signatures = @(@{ label = $label })
        activeSignature = 0
        activeParameter = $commas
    }
}

function Get-CodeActions([string]$Uri, [string]$Text, $Diagnostics) {
    $actions = New-Object System.Collections.Generic.List[hashtable]
    $lines = $Text -split "`r?`n"
    $line0 = if ($lines.Count -gt 0) { $lines[0] } else { '' }
    foreach ($d in @($Diagnostics)) {
        $code = [string]$d.code
        if ($code -eq 'E_CAP_UNDECLARED') {
            $capStr = if ($Text -match '\b(out|argv|argc|fsr|fsw)\b') { 'cap[io]' } else { 'cap[ffi]' }
            if ($line0 -notmatch '\bcap\[') {
                $newLine0 = "$line0 $capStr"
                $actions.Add(@{
                    title = "Add $capStr to header"
                    kind = 'quickfix'
                    edit = @{
                        changes = @{
                            $Uri = @(@{
                                range = @{
                                    start = @{ line = 0; character = 0 }
                                    end   = @{ line = 0; character = $line0.Length }
                                }
                                newText = $newLine0
                            })
                        }
                    }
                })
            }
        } elseif ($code -eq 'E_CONST_UNKNOWN') {
            $actions.Add(@{
                title = 'Insert const[NEW_CONST=0]'
                kind = 'quickfix'
                edit = @{
                    changes = @{
                        $Uri = @(@{
                            range = @{
                                start = @{ line = 1; character = 0 }
                                end   = @{ line = 1; character = 0 }
                            }
                            newText = "const[NEW_CONST=0]`n"
                        })
                    }
                }
            })
        } elseif ($code -eq 'E_FFI_EXPORT') {
            $dLine = if ($null -ne $d.range -and $null -ne $d.range.start) { [int]$d.range.start.line } else { 0 }
            if ($dLine -ge 0 -and $dLine -lt $lines.Count -and $lines[$dLine] -match 'SetPixel' -and $lines[$dLine] -match 'user32\.dll') {
                $fixed = $lines[$dLine] -replace 'user32\.dll', 'gdi32.dll'
                $actions.Add(@{
                    title = 'Fix SetPixel DLL to gdi32.dll'
                    kind = 'quickfix'
                    edit = @{
                        changes = @{
                            $Uri = @(@{
                                range = @{
                                    start = @{ line = $dLine; character = 0 }
                                    end   = @{ line = $dLine; character = $lines[$dLine].Length }
                                }
                                newText = $fixed
                            })
                        }
                    }
                })
            }
        }
    }
    return @($actions.ToArray())
}

$workspaceRoot = $repoRoot
$shutdownSeen = $false
while ($true) {
    $msg = Read-LspMessage
    if ($null -eq $msg) { break }
    $method = [string]$msg.method
    $hasId = ($null -ne $msg.id)
    switch ($method) {
        'initialize' {
            if ($msg.params.rootUri) {
                $wp = Uri-ToPath ([string]$msg.params.rootUri)
                if ($wp -and (Test-Path -LiteralPath $wp)) { $workspaceRoot = $wp }
            } elseif ($msg.params.rootPath) {
                $wp = [string]$msg.params.rootPath
                if ($wp -and (Test-Path -LiteralPath $wp)) { $workspaceRoot = $wp }
            }
            Send-LspMessage @{
                jsonrpc = '2.0'
                id = $msg.id
                result = @{
                    capabilities = @{
                        textDocumentSync = 1
                        hoverProvider = $true
                        documentSymbolProvider = $true
                        workspaceSymbolProvider = $true
                        signatureHelpProvider = @{ triggerCharacters = @('(', ',') }
                        codeActionProvider = $true
                        executeCommandProvider = @{ commands = @('rune.rustGlue') }
                        documentFormattingProvider = $true
                        completionProvider = @{ triggerCharacters = @('(', '[', '.', ':') }
                        definitionProvider = $true
                        referencesProvider = $true
                        renameProvider = $true
                    }
                    serverInfo = @{ name = 'rune-lsp'; version = '0.3.0' }
                }
            }
        }
        'initialized' { }
        'textDocument/didOpen' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = [string]$msg.params.textDocument.text
            $docs[$uri] = $txt
            Publish-Diagnostics $uri $txt
        }
        'textDocument/didChange' {
            $uri = [string]$msg.params.textDocument.uri
            $changes = $msg.params.contentChanges
            if ($changes -and $changes.Count -gt 0) {
                $txt = [string]$changes[$changes.Count - 1].text
                $docs[$uri] = $txt
                Publish-Diagnostics $uri $txt
            }
        }
        'textDocument/didClose' {
            $uri = [string]$msg.params.textDocument.uri
            $docs.Remove($uri)
        }
        'textDocument/hover' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $word = Get-WordAt $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            $md = $null
            if ($builtinDocs.ContainsKey($word)) { $md = $builtinDocs[$word] }
            elseif ($apiDocs.ContainsKey($word)) { $md = $apiDocs[$word] }
            $rust = Get-RustHover $uri $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            if ($rust) { $md = $rust }
            $res = if ($md) { @{ contents = @{ kind = 'markdown'; value = $md } } } else { $null }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $res }
        }
        'textDocument/documentSymbol' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $syms = Get-DocumentSymbols $txt
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @($syms) }
        }
        'textDocument/completion' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $items = Get-RustCompletions $uri $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            if ($null -eq $items) { $items = Get-Completions $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character) }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @{ isIncomplete = $false; items = @($items) } }
        }
        'textDocument/definition' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $ln = [int]$msg.params.position.line
            $ch = [int]$msg.params.position.character
            $loc = Find-UseTargetAt $txt $ln $ch $uri $workspaceRoot
            if ($null -eq $loc) {
                $word = Get-WordAt $txt $ln $ch
                $loc = Find-Definition $uri $txt $word
                if ($null -eq $loc -and $word) {
                    foreach ($m in [regex]::Matches($txt, '\buse\[([^\]]+)\]')) {
                        $rel = $m.Groups[1].Value.Trim()
                        $cand = Join-Path $repoRoot $rel
                        if (Test-Path -LiteralPath $cand) {
                            $loc = Find-Definition (Path-ToUri $cand) ([IO.File]::ReadAllText($cand)) $word
                            if ($null -ne $loc) { break }
                        }
                    }
                }
                if ($null -eq $loc -and $word) {
                    $wsHits = Scan-WorkspaceSymbols $workspaceRoot $word
                    $exact = @($wsHits | Where-Object { $_.name -eq $word })
                    if ($exact.Count -gt 0) { $loc = $exact[0].location }
                }
            }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $loc }
        }
        'textDocument/references' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $word = Get-WordAt $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            $all = New-Object System.Collections.Generic.List[hashtable]
            $seenRef = @{}
            foreach ($r in (Find-References $uri $txt $word)) {
                $rk = "$($r.uri)|$($r.range.start.line)|$($r.range.start.character)"
                if (-not $seenRef.ContainsKey($rk)) { $seenRef[$rk] = $true; $all.Add($r) }
            }
            if ($word) {
                foreach ($k in $docs.Keys) {
                    if ($k -eq $uri) { continue }
                    foreach ($r in (Find-References $k $docs[$k] $word)) {
                        $rk = "$($r.uri)|$($r.range.start.line)|$($r.range.start.character)"
                        if (-not $seenRef.ContainsKey($rk)) { $seenRef[$rk] = $true; $all.Add($r) }
                    }
                }
                foreach ($m in [regex]::Matches($txt, '\buse\[([^\]]+)\]')) {
                    $rel = $m.Groups[1].Value.Trim()
                    $cand = Join-Path $repoRoot $rel
                    if (Test-Path -LiteralPath $cand) {
                        $cUri = Path-ToUri $cand
                        foreach ($r in (Find-References $cUri ([IO.File]::ReadAllText($cand)) $word)) {
                            $rk = "$($r.uri)|$($r.range.start.line)|$($r.range.start.character)"
                            if (-not $seenRef.ContainsKey($rk)) { $seenRef[$rk] = $true; $all.Add($r) }
                        }
                    }
                }
            }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @($all.ToArray()) }
        }
        'workspace/symbol' {
            $q = if ($null -ne $msg.params.query) { [string]$msg.params.query } else { '' }
            $wsSyms = Scan-WorkspaceSymbols $workspaceRoot $q
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @($wsSyms) }
        }
        'textDocument/signatureHelp' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $sh = Get-SignatureHelp $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $sh }
        }
        'textDocument/codeAction' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $diags = $msg.params.context.diagnostics
            $acts = @(Get-CodeActions $uri $txt $diags) + @(Get-RustGlueActions $uri $diags) | Where-Object { $_ }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @($acts) }
        }
        'workspace/executeCommand' {
            $a = @($msg.params.arguments)
            if ($msg.params.command -ne 'rune.rustGlue' -or $a.Count -lt 2) {
                Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; error = @{ code = -32602; message = 'Unknown command' } }
            } else {
                $uri = [string]$a[0]
                $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
                $line = if ($a.Count -gt 2) { [int]$a[2] } else { -1 }
                $r = Invoke-RustGlue $uri ([string]$a[1]) $line $txt
                Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $r }
                Send-LspMessage @{ jsonrpc = '2.0'; method = 'window/showMessage'; params = @{ type = $(if ($r.ok) { 3 } else { 1 }); message = $r.text } }
                if ($txt) { Publish-Diagnostics $uri $txt }
            }
        }
        'textDocument/rename' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $word = Get-WordAt $txt ([int]$msg.params.position.line) ([int]$msg.params.position.character)
            $newName = [string]$msg.params.newName
            $res = Build-RenameEdit $uri $txt $word $newName
            if ($res.error) {
                Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; error = $res.error }
            } else {
                Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $res }
            }
        }
        'textDocument/formatting' {
            $uri = [string]$msg.params.textDocument.uri
            $txt = if ($docs.ContainsKey($uri)) { $docs[$uri] } else { '' }
            $tmp = Join-Path $env:TEMP ("rune_lsp_fmt_" + $PID + ".rn")
            [IO.File]::WriteAllText($tmp, $txt, $utf8)
            $edits = @()
            try {
                Push-Location $repoRoot
                $prevEap = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                $fmtOut = (& $Compiler fmt $tmp --allow-cap=ffi,io,cli,fs.r,fs.w 2>&1) -join "`n"
                $ec = $LASTEXITCODE
                $ErrorActionPreference = $prevEap
                Pop-Location
                if ($ec -eq 0 -and $fmtOut.Trim()) {
                    $lines = $txt -split "`n"
                    $endLine = [Math]::Max(0, $lines.Count - 1)
                    $endChar = $lines[$endLine].Length
                    $edits += @{
                        range = @{
                            start = @{ line = 0; character = 0 }
                            end   = @{ line = $endLine; character = $endChar }
                        }
                        newText = $fmtOut.Trim() + "`n"
                    }
                }
            } finally {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = @($edits) }
        }
        'shutdown' {
            $shutdownSeen = $true
            Send-LspMessage @{ jsonrpc = '2.0'; id = $msg.id; result = $null }
        }
        'exit' {
            if ($shutdownSeen) { exit 0 } else { exit 1 }
        }
        default {
            if ($hasId) {
                Send-LspMessage @{
                    jsonrpc = '2.0'
                    id = $msg.id
                    error = @{ code = -32601; message = "Method not found: $method" }
                }
            }
        }
    }
}
