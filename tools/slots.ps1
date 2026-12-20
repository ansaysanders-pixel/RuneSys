# Optional named-operand frontend. No expression evaluation or code execution.
param([Parameter(Mandatory,Position=0)][string]$Path)
$ErrorActionPreference = 'Stop'
$tokens = [Collections.Generic.List[string]]::new()
$slot = -1
$lineNo = 0
foreach ($line in (Get-Content -LiteralPath $Path -Encoding utf8)) {
    $lineNo++
    $s = ($line -split '//',2)[0].Trim()
    if (!$s) {continue}
    if (!$tokens.Count) {
        if ($s -cnotmatch '^r4(?:\s+\w+\[[^\s\]]+\])*$') {throw "line $lineNo expected r4 header"}
        $tokens.Add($s)
        continue
    }
    if ($s -cmatch '^[ubxmc]*:[ub]$') {
        $slot = $s.IndexOf(':')
        $symbols = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
        for ($i=0; $i -lt $slot; $i++) { $symbols.Add("p$i", $i) }
        $tokens.Add($s)
        continue
    }
    if ($slot -lt 0) {throw "line $lineNo missing function signature"}
    $parts = $s -split '=',2
    $name = ''
    if ($parts.Length -eq 2) {
        $name = $parts[0].Trim()
        if ($name -cnotmatch '^[a-zA-Z_]\w*$' -or $symbols.ContainsKey($name)) {
            throw "line $lineNo invalid or duplicate slot"
        }
    }
    $words = $parts[-1].Trim() -split '\s+'
    $op = $words[0]
    if ($op -cnotmatch '^[a-z][a-z0-9]*(?:\[[0-9a-fA-F]+\])?$') {throw "line $lineNo invalid opcode"}
    $control = $op -in 'loop','if','else','brf','end','ret'
    if ($control -and $name) {throw "line $lineNo control has no result"}
    for ($i=1; $i -lt $words.Count; $i++) {
        $arg = $words[$i]
        if ($arg -match '^#([0-9]+)$') { $v = [int]$Matches[1] }
        elseif ($symbols.ContainsKey($arg)) { $v = $symbols[$arg] }
        else {throw "line $lineNo unknown slot $arg"}
        if ($v -lt 10) { $op += "$v" } else { $op += "($v)" }
    }
    $tokens.Add($op)
    if (!$control) {
        if ($name) { $symbols.Add($name,$slot) }
        $slot++
    }
}
if ($slot -lt 0) {throw 'no function'}
$tokens -join ' '
