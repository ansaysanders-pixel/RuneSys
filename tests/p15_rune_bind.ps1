# rune-bind: direct third-party crate calls, compile-time checks, run-time handle checks, editor support.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$script:n = 0
function Check([string]$Name, [bool]$Ok, [string]$Info = '') {
    if (-not $Ok) { throw "FAIL $Name $Info" }
    $script:n++; Write-Output "PASS $Name"
}
function Invoke-Native([string]$Exe, [string[]]$ArgList) {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = (& $Exe @ArgList 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $c = $LASTEXITCODE; $ErrorActionPreference = $prev
    return @{ out = $o; code = $c }
}
$r = Invoke-Native 'cargo' @('build', '--release', '--manifest-path', 'tools/rune-bind/Cargo.toml')
Check 'build_rune_bind' ($r.code -eq 0) $r.out
$bind = (Resolve-Path 'tools/rune-bind/target/release/rune-bind.exe').Path
$dir = 'examples/rust_crates_direct'
$man = "$dir/Rune.toml"
New-Item -ItemType Directory -Force build | Out-Null

foreach ($opt in @($false, $true)) {
    $tag = if ($opt) { 'opt' } else { 'def' }
    $exe = "build/p15_direct_$tag.exe"
    $a = @('build', $man, '-o', $exe); if ($opt) { $a += '--opt' }
    $r = Invoke-Native $bind $a
    Check "build_$tag" ($r.code -eq 0) $r.out
    $r = Invoke-Native ".\$exe" @()
    Check "run_$tag" ($r.code -eq 42) "exit=$($r.code) $($r.out)"
}

function Test-Source([string]$Name, [string]$Body) {
    $f = "build/p15_$Name.rn"
    [IO.File]::WriteAllText((Join-Path (Get-Location) $f), "r4 named cap[ffi]`n:u`n$Body`n", [Text.ASCIIEncoding]::new())
    $r = Invoke-Native $bind @('build', $man, '--entry', $f, '-o', "build/p15_$Name.exe")
    if ($r.code -ne 0) { return $r }
    return Invoke-Native ".\build\p15_$Name.exe" @()
}
$pat = 'p=bytes[61] q=sptr(p) n=lit[1]'
$r = Test-Source 'unknown' "$pat`nrust[regex::Regex::nwe](q,n)"
Check 'reject_unknown_path' ($r.code -eq 1 -and $r.out -match 'line 4: unknown Rust path') $r.out
$r = Test-Source 'arity' "$pat`nrust[regex::Regex::new](q)"
Check 'reject_wrong_arity' ($r.code -eq 1 -and $r.out -match 'takes 2 arguments') $r.out
$r = Test-Source 'uaf' "$pat`nh=rust[regex::Regex::new](q,n) f=rust[rb_free](h)`nrust[regex::Regex::is_match](h,q,n)"
Check 'trap_use_after_free' ($r.code -eq 101 -and $r.out -match 'is invalid') $r.out
$r = Test-Source 'type' "$pat`nh=rust[regex::Regex::new](q,n)`nrust[serde_json::Value::is_null](h)"
Check 'trap_wrong_type' ($r.code -eq 101 -and $r.out -match 'expected serde_json') $r.out
$r = Test-Source 'owner' "$pat`nh=rust[regex::Regex::new](q,n) it=rust[regex::Regex::find_iter](h,q,n) f=rust[rb_free](h)`nrust[regex::Matches::next](it)"
Check 'trap_freed_owner' ($r.code -eq 101 -and $r.out -match 'is invalid') $r.out

# Language server
$psi = New-Object Diagnostics.ProcessStartInfo 'powershell', '-NoProfile -ExecutionPolicy Bypass -File tools/rune_lsp.ps1'
$psi.WorkingDirectory = (Get-Location).Path
$psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
$p = [Diagnostics.Process]::Start($psi)
try {
    function Send($o) {
        $b = [Text.Encoding]::UTF8.GetBytes(($o | ConvertTo-Json -Depth 12 -Compress))
        $h = [Text.Encoding]::ASCII.GetBytes("Content-Length: $($b.Length)`r`n`r`n")
        $s = $p.StandardInput.BaseStream; $s.Write($h, 0, $h.Length); $s.Write($b, 0, $b.Length); $s.Flush()
    }
    function Receive {
        $s = $p.StandardOutput.BaseStream; $h = ''
        while (-not $h.EndsWith("`r`n`r`n")) { $c = $s.ReadByte(); if ($c -lt 0) { throw 'LSP closed' }; $h += [char]$c }
        $len = [int]([regex]::Match($h, 'Content-Length:\s*(\d+)').Groups[1].Value)
        $b = New-Object byte[] $len; $k = 0
        while ($k -lt $len) { $k += $s.Read($b, $k, $len - $k) }
        return [Text.Encoding]::UTF8.GetString($b) | ConvertFrom-Json
    }
    function Wait-For([scriptblock]$Test) { for ($i = 0; $i -lt 20; $i++) { $m = Receive; if (& $Test $m) { return $m } }; throw 'no LSP reply' }
    $uri = ([Uri](Join-Path (Resolve-Path $dir).Path 'probe.rn')).AbsoluteUri
    Send @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{} }
    [void](Wait-For { param($m) $m.id -eq 1 })
    $text = "r4 named cap[ffi]`n:u`n$pat`nh=rust[regex::Regex::ne"
    Send @{ jsonrpc = '2.0'; method = 'textDocument/didOpen'; params = @{ textDocument = @{ uri = $uri; text = $text } } }
    Send @{ jsonrpc = '2.0'; id = 2; method = 'textDocument/completion'; params = @{ textDocument = @{ uri = $uri }; position = @{ line = 3; character = 23 } } }
    $m = Wait-For { param($m) $m.id -eq 2 }
    Check 'lsp_completion' (@($m.result.items | ForEach-Object { $_.label }) -contains 'regex::Regex::new')
    $bad = "r4 named cap[ffi]`n:u`n$pat`nrust[regex::Regex::new](q)"
    Send @{ jsonrpc = '2.0'; method = 'textDocument/didChange'; params = @{ textDocument = @{ uri = $uri }; contentChanges = @(@{ text = $bad }) } }
    $m = Wait-For { param($m) $m.method -eq 'textDocument/publishDiagnostics' -and @($m.params.diagnostics | Where-Object { $_.message -match 'takes 2 arguments' }).Count -gt 0 }
    Check 'lsp_diagnostic' ($m.params.diagnostics[0].range.start.line -eq 3)
    $good = "r4 named cap[ffi]`n:u`n$pat`nrust[regex::Regex::new](q,n)"
    Send @{ jsonrpc = '2.0'; method = 'textDocument/didChange'; params = @{ textDocument = @{ uri = $uri }; contentChanges = @(@{ text = $good }) } }
    $m = Wait-For { param($m) $m.method -eq 'textDocument/publishDiagnostics' }
    Check 'lsp_clean' (@($m.params.diagnostics).Count -eq 0) ($m | ConvertTo-Json -Depth 8 -Compress)
} finally { if (-not $p.HasExited) { $p.Kill() } }
Write-Output "P15_ALL_PASS checks=$script:n"
