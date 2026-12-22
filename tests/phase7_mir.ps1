# Inspect native r4 MIR. Do not run example binaries or external translation tools.
param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc=(Resolve-Path $Compiler).Path
    $digest=(Get-FileHash $rc).Hash
    $graphs=0
    $nodes=0
    $defs=0
    $edges=0
    $uses=0
    $bare=0
    $functions=0
    foreach ($file in Get-ChildItem examples/*.rn -File) {
        $header=Get-Content -LiteralPath $file.FullName -First 1
        if ($header -notmatch '^r4 ' -or $header -match '^r4 rust') { continue }
        $path="examples/$($file.Name)"
        $response=& $rc mir $path --allow-cap=cli,io,ffi,fs.r,fs.w
        if ($LASTEXITCODE) { throw "MIR failed $path $response" }
        $graph=$response | ConvertFrom-Json
        if (!$graph.ok -or !$graph.typed -or !$graph.nodes.Count) { throw "Missing typed graph $path" }
        if ($header -match ' bare\[') {
            if ($graph.domain -ne 'bare') { throw "Missing bare domain $path" }
            $bare++
        }
        $graphs++
        foreach ($fn in ($graph.nodes | Group-Object fn)) {
            $functions++
            $types=@{}
            $index=0
            foreach ($node in $fn.Group) {
                $nodes++
                $where="$path fn $($fn.Name) node $index $($node.token)"
                if ($node.id -ne $index) { throw "Unexpected id $where" }
                if ($node.uses.Count -ne $node.use_types.Count) { throw "Operand count $where" }
                for ($j=0;$j -lt $node.uses.Count;$j++) {
                    $uses++
                    $slot=[int]$node.uses[$j]
                    $ty=$node.use_types[$j]
                    if ($ty -notmatch '^[ubxmcpvwe]$') { throw "Unknown operand type $where slot $slot" }
                    if ($types.ContainsKey($slot) -and $types[$slot] -ne $ty) { throw "Inconsistent operand $where slot $slot" }
                    $types[$slot]=$ty
                }
                if ($null -ne $node.def) {
                    $defs++
                    $dst=[int]$node.def
                    if ($types.ContainsKey($dst) -or $node.type -notmatch '^[ubxmcpvwe]$') { throw "Bad definition $where slot $dst" }
                    $types[$dst]=$node.type
                }
                foreach ($target in $node.succ) {
                    $edges++
                    if ($target -lt 0 -or $target -ge $fn.Count) { throw "Edge outside function $where" }
                    if ($node.reachable -and !$fn.Group[$target].reachable) { throw "Reachability mismatch $where" }
                }
                if ($null -ne $node.implicit_return -and $node.implicit_return -notin $node.live_out) { throw "Missing return use $where" }
                $index++
            }
            # Recompute reachability from the entry, including unreachable SCCs.
            $seen=[Collections.Generic.HashSet[int]]::new()
            $pending=[Collections.Generic.Stack[int]]::new()
            $pending.Push(0)
            while ($pending.Count) {
                $id=$pending.Pop()
                if (!$seen.Add($id)) { continue }
                foreach ($target in $fn.Group[$id].succ) { $pending.Push($target) }
            }
            # Solve IN = USE union (OUT minus DEF) independently of the reported sets.
            $inSets=@{}
            $outSets=@{}
            foreach ($node in $fn.Group) {
                $id=[int]$node.id
                if ($seen.Contains($id) -ne $node.reachable) { throw "Reachability $path fn $($fn.Name) node $id" }
                $inSets[$id]=[Collections.Generic.HashSet[int]]::new([int[]]$node.uses)
                $outSets[$id]=[Collections.Generic.HashSet[int]]::new()
                if ($null -ne $node.implicit_return) { [void]$outSets[$id].Add($node.implicit_return) }
            }
            do {
                $changed=$false
                for ($i=$fn.Count-1;$i -ge 0;$i--) {
                    $node=$fn.Group[$i]
                    $before=$inSets[$i].Count
                    foreach ($target in $node.succ) { $outSets[$i].UnionWith($inSets[[int]$target]) }
                    foreach ($slot in $outSets[$i]) {
                        if ($null -eq $node.def -or $slot -ne $node.def) { [void]$inSets[$i].Add($slot) }
                    }
                    if ($inSets[$i].Count -ne $before) { $changed=$true }
                }
            } while ($changed)
            foreach ($node in $fn.Group) {
                $id=[int]$node.id
                if (!$inSets[$id].SetEquals([int[]]$node.live_in) -or !$outSets[$id].SetEquals([int[]]$node.live_out)) {
                    throw "Liveness $path fn $($fn.Name) node $id $($node.token)"
                }
            }
        }
    }
    if (!$graphs -or $digest -ne (Get-FileHash $rc).Hash) { throw 'Empty corpus or compiler changed' }
    "PASS native r4 graphs=$graphs bare=$bare functions=$functions nodes=$nodes defs=$defs uses=$uses edges=$edges sha256=$digest"
} finally { Pop-Location }
