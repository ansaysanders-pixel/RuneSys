# Exercise pointer origin sets on both sides of bitset word boundaries.
# Generate only test inputs. Never run the resulting binaries.
param([string]$Compiler = '.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc=(Resolve-Path $Compiler).Path
    $sha=(Get-FileHash $rc).Hash
    $dir='bootstrap/out/phase7-origins-'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $count=0
    foreach ($slot in 2,3,31,63,64,65,127,128,129,191,255,256,300,511,512,513,999) {
        $header='r4 named cap[ffi] :u n=lit[8] z=lit[0] '+('lit[0] '*($slot-2))+
            'a=mnew(n) msetlen(a,n) b=mnew(n) msetlen(b,n) p=mptr(a) q=mptr(b) '+
            'cond=lt(z,n) x=sel(cond,p,q) y=add(z,x) r=sub(y,z) '
        foreach ($owner in 'a','b','other') {
            $good=$owner -eq 'other'
            $tail=if ($good) {
                'other=mnew(n) mfree(other) v=prq(r) mfree(a) mfree(b) add(z,v)'
            } else { "mfree($owner) prq(r)" }
            $src="$dir/origin-$slot-$owner.rn"
            $exe="$dir/origin-$slot-$owner.exe"
            [IO.File]::WriteAllText("$pwd/$src",$header+$tail,[Text.Encoding]::ASCII)
            foreach ($mode in 'check','build') {
                $flags=@('--allow-cap=ffi')
                if ($mode -eq 'build') { $flags+=@('--opt','-o',$exe) }
                $result=& $rc $mode $src @flags
                $status=$LASTEXITCODE
                $emitted=Test-Path -LiteralPath $exe
                if ($good) {
                    if ($status -or $emitted -ne ($mode -eq 'build')) { throw "$mode $src $result" }
                } elseif ($status -ne 1 -or $result -notmatch 'E_MIR_INVALIDATED' -or $emitted) {
                    throw "$mode $src expected rejection without output, got $status $result"
                }
                $count++
            }
        }
    }
    if ($sha -ne (Get-FileHash $rc).Hash) { throw 'Compiler changed during test' }
    "PASS pointer origins checks=$count sha256=$sha"
} finally { Pop-Location }
