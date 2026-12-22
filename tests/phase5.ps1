param([string]$CompilerPath = '.\runec.exe')
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $rc = (Resolve-Path $CompilerPath).Path
    $dir = 'bootstrap/out/p5_' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $script:passed = 0
    function Check-Result($ok, $msg) {
        if (!$ok) { throw "phase5 $msg" }
        $script:passed++
    }
    function Write-Source($name,$source) {
        $path="$dir/$name.rn"
        [IO.File]::WriteAllText("$pwd/$path",$source,[Text.Encoding]::ASCII)
        $path
    }
    function Check-Program($src) {
        foreach ($mode in 'default','opt') {
            $flags=@('--allow-cap=ffi')
            if ($mode -eq 'opt') { $flags+='--opt' }
            $exe="$dir/demo_$mode.exe"
            $built=& $rc build $src -o $exe @flags
            Check-Result ($LASTEXITCODE -eq 0) "$src $mode build $built"
            & $exe
            Check-Result ($LASTEXITCODE -eq 42) "$src $mode returned $LASTEXITCODE"
        }
    }
    function Reject($errorCode,[string[]]$commands) {
        $log=& $rc @commands
        Check-Result ($LASTEXITCODE -ne 0 -and ($log -join ' ') -match $errorCode) "$commands expected $errorCode got $log"
    }
    # Minimal single-member AMD64 archive, optional external REL32 at .text+1.
    function Write-Archive([string]$name,[byte[]]$code,[string]$dependency='', [int]$relType=4) {
        $ascii=[Text.Encoding]::ASCII
        $ms=[IO.MemoryStream]::new()
        $w=[IO.BinaryWriter]::new($ms)
        $relCount=[int]($dependency.Length -gt 0)
        $off=60+$code.Length
        $w.Write([uint16]0x8664)
        $w.Write([uint16]1)
        $w.Write([int]0)
        $w.Write([int]($off+10*$relCount))
        $w.Write([int](1+$relCount))
        $w.Write([int]0)
        $w.Write($ascii.GetBytes('.text'.PadRight(8,[char]0)))
        $w.Write([long]0)
        $w.Write([int]$code.Length)
        $w.Write([int]60)
        $w.Write([int]($relCount*$off))
        $w.Write([int]0)
        $w.Write([int]$relCount)
        $w.Write([int]0x60500020)
        $w.Write($code)
        if ($dependency) {
            $w.Write([int]1)
            $w.Write([int]1)
            $w.Write([uint16]$relType)
        }
        $strings=@()
        $offset=4
        foreach ($sym in @($name,$dependency)) {
            if (!$sym) { continue }
            if ($sym.Length -gt 8) {
                $w.Write([int]0)
                $w.Write([int]$offset)
                $strings+=$sym
                $offset+=$sym.Length+1
            } else {
                $w.Write($ascii.GetBytes($sym.PadRight(8,[char]0)))
            }
            $w.Write([int]0)
            $w.Write([uint16]($sym -eq $name))
            $w.Write([uint16]32)
            $w.Write([uint16]2)
        }
        $w.Write([int]$offset)
        foreach ($str in $strings) { $w.Write($ascii.GetBytes($str+[char]0)) }
        $raw=$ms.ToArray()
        $w.Dispose()
        $header="!<arch>`n"+'test.o/'.PadRight(16)+'0'.PadRight(12)+'0'.PadRight(6)+'0'.PadRight(6)+'644'.PadRight(8)+([string]$raw.Length).PadRight(10)+"```n"
        [byte[]]$data=$ascii.GetBytes($header)+$raw
        if ($raw.Length % 2) { $data+=10 }
        $path="$dir/$name.rlib"
        [IO.File]::WriteAllBytes("$pwd/$path",$data)
        $path
    }
    $leaf=Write-Archive leaf @(0x48,0x8d,0x04,0x11,0xc3)
    $mid=Write-Archive middle @(0xe9,0,0,0,0) leaf
    $top=Write-Archive entry @(0xe9,0,0,0,0) middle
    $store=Write-Archive pair @(0x48,0x89,0x11,0x4c,0x89,0x41,8,0x48,0x89,0xc8,0xc3)
    $prefix="r4 named cap[ffi] rlib_abi[c]"
    $main=":u a=lit[19] b=lit[23] rcall(0,a,b)"
    Check-Program (Write-Source single "$prefix rlib[$leaf : leaf : uu:u] $main")
    Check-Program (Write-Source triple "$prefix rlib_dep[$leaf] rlib_dep[$mid] rlib[$top : entry : uu:u] $main")
    # Transitive lookup must ignore static definitions and reject duplicate exports.
    $shadow="$dir/shadow.rlib"
    $clone="$dir/clone.rlib"
    $leafBytes=[IO.File]::ReadAllBytes("$pwd/$leaf")
    [IO.File]::WriteAllBytes("$pwd/$clone",$leafBytes)
    [IO.File]::WriteAllBytes("$pwd/$dir/leaf.obj",$leafBytes[68..($leafBytes.Length-1)])
    Check-Program (Write-Source raw_obj "$prefix rlib_dep[$dir/leaf.obj] rlib[$mid : middle : uu:u] $main")
    $leafBytes[68+60+5+16]=3
    [IO.File]::WriteAllBytes("$pwd/$shadow",$leafBytes)
    Reject E_RLIB_UNRESOLVED @('check',(Write-Source private_dep "$prefix rlib_dep[$shadow] rlib[$mid : middle : uu:u] $main"),'--allow-cap=ffi')
    Reject E_RLIB_AMBIGUOUS @('check',(Write-Source dup_dep "$prefix rlib_dep[$leaf] rlib_dep[$clone] rlib[$mid : middle : uu:u] $main"),'--allow-cap=ffi')
    Check-Program (Write-Source skip_static "$prefix rlib_dep[$shadow] rlib_dep[$leaf] rlib[$mid : middle : uu:u] $main")
    Check-Program (Write-Source sret "$prefix rlib[$store : pair : uuu:u] :u n=lit[16] buf=mnew(n) msetlen(buf,n) a=lit[19] b=lit[23] r=rcall_sret(0,buf,a,b) z=lit[0] k=lit[1] l=mgetq(buf,z) h=mgetq(buf,k) mfree(buf) add(l,h)")
    Reject E_RLIB_UNRESOLVED @('build',(Write-Source missing "$prefix rlib[$top : entry : uu:u] $main"),'--allow-cap=ffi','-o',"$dir/missing.exe")
    Reject E_RLIB_ABI @('check',(Write-Source wrongabi "r4 named cap[ffi] rlib_abi[bad] rlib[$leaf : leaf : uu:u] $main"),'--allow-cap=ffi')

    $badrel=Write-Archive reloc @(0xe9,0,0,0,0) leaf 1
    Reject E_RLIB_RELOCATION @('build',(Write-Source badrel "$prefix rlib_dep[$leaf] rlib[$badrel : reloc : uu:u] $main"),'--allow-cap=ffi','-o',"$dir/rel.exe")
    $badbytes=[IO.File]::ReadAllBytes("$pwd/$leaf")
    [IO.File]::WriteAllBytes("$pwd/$dir/cut.rlib",$badbytes[0..80])
    Reject E_RLIB_FORMAT @('check',(Write-Source cut "$prefix rlib[$dir/cut.rlib : leaf : uu:u] $main"),'--allow-cap=ffi')
    Reject E_RLIB_ABI @('check',(Write-Source twice "$prefix rlib_abi[c] rlib[$leaf : leaf : uu:u] $main"),'--allow-cap=ffi')
    foreach($file in 'p5_ptr_cb','p5_loan','p5_ffi_spec','p5_arith') {
        Check-Program "examples/$file.rn"
    }
    Reject E_SURFACE_ARITY @('check',(Write-Source empty 'r4 named cap[ffi] :u p=ptr() lit[0]'),'--allow-cap=ffi')
    $kernel=& $rc prove --verify-compiler | ConvertFrom-Json
    Check-Result ($LASTEXITCODE -eq 0 -and $kernel.status -eq 'TESTED' -and $kernel.test_cases -gt 100) 'kernel tests'
    Reject E_KERNEL_SOUNDNESS_FAIL @('prove','--verify-compiler','--kernel-fault-test')
    $arith='examples/p5_arith.rn'
    $result=& $rc prove --e2e --require-result $arith | ConvertFrom-Json
    Check-Result ($LASTEXITCODE -eq 0 -and $result.integer_result_checked -and $result.return_u64 -eq 42 -and $result.semantic_proof -eq $false) 'integer semantics'
    Reject E_TV_X64_MISMATCH @('prove','--e2e','--tv-frame-fault',$arith)
    Reject E_TV_SEMANTIC_MISMATCH @('prove','--e2e','--tv-value-fault',$arith)
    $ffi='examples/p5_ffi_spec.rn'
    $result=& $rc prove --e2e $ffi --allow-cap=ffi | ConvertFrom-Json
    Check-Result ($LASTEXITCODE -eq 0 -and $result.mode -eq 'conditional-ffi-e2e' -and $result.ffi_specs_checked -eq 1 -and !$result.integer_result_checked) 'conditional ffi'
    Reject E_CAP_DENIED @('prove','--e2e',$ffi)
    Reject E_TV_UNSUPPORTED @('prove','--e2e','--require-result',$ffi,'--allow-cap=ffi')
    $text=Get-Content -Raw $ffi
    $specs=@{
        'E_TV_FFI_SIGNATURE'='ffi_spec[x::u]'
        'E_TV_FFI_DUPLICATE'='ffi_spec[0::u] ffi_spec[0::u]'
        'E_TV_FFI_ARITY'='ffi_spec[0:u:u]'
        'E_TV_FFI_UNSPECIFIED'='ffi_spec[1::u]'
    }
    foreach($code in $specs.Keys) {
        $src=Write-Source $code ($text.Replace('ffi_spec[0::u]',$specs[$code]))
        Reject $code @('prove','--e2e',$src,'--allow-cap=ffi')
        Reject $code @('check',$src,'--allow-cap=ffi')
    }
    $loan=Get-Content -Raw examples/p5_loan.rn
    $good=& $rc prove examples/p5_loan.rn --allow-cap=ffi | ConvertFrom-Json
    Check-Result ($LASTEXITCODE -eq 0 -and $good.scope -eq 'declared-events' -and $good.threads_verified -eq 1) 'loan proof'
    $number=0
    foreach($bad in 'mfree(work) join(t)','v=prq(p) join(t)','v=prq(q) join(t)','s=spawn(0,p) join(s) join(t)','v=mptr(work) join(t)') {
        $number++
        $src=Write-Source "alias$number" ($loan.Replace('p=ptr(work)','p=ptr(work) q=mptr(work)').Replace('join(t)',$bad))
        foreach ($mode in 'check','prove') {
            Reject E_RACE_USE_AFTER_SPAWN @($mode,$src,'--allow-cap=ffi')
        }
    }
    foreach($bad in 'join(t) join(t)','join(unknown)') {
        Reject E_RACE_JOIN @('prove',(Write-Source wrongjoin ($loan.Replace('join(t)',$bad))),'--allow-cap=ffi')
    }
    Reject E_RACE_UNJOINED @('prove',(Write-Source leaked ($loan.Replace('join(t)',''))),'--allow-cap=ffi')
    Reject E_SYNTAX @('prove',(Write-Source syntax ($loan.Replace('join(t)','join(t) bogus(work)'))),'--allow-cap=ffi')
    Reject E_RACE_UNSUPPORTED @('prove',(Write-Source conditional ($loan.Replace('join(t)','ok=eq(n,n) if(ok) join(t) end'))),'--allow-cap=ffi')
    Check-Result ($good.source_sha256 -eq (Get-FileHash examples/p5_loan.rn).Hash) 'certificate must bind the original source'
    $lowered=& $rc fmt examples/p5_loan.rn --allow-cap=ffi
    Check-Result ($LASTEXITCODE -eq 0 -and $lowered -match 'lit\[4294967295\]' -and $lowered -match ' exit') 'join must not release on timeout or error'
    $locks='r4 named region[nll,conc] :u n=lit[8] a=mnew(n) b=mnew(n) c=mnew(n) '
    $order='lock(a) lock(b) unlock(b) unlock(a) lock(b) lock(c) unlock(c) unlock(b) '
    $cycle=$locks+$order+'lock(c) lock(a) unlock(a) unlock(c) lit[0]'
    Reject E_RACE_DEADLOCK_ORDER @('prove',(Write-Source cycle $cycle),'--allow-cap=ffi')
    Reject E_RACE_DEADLOCK_ORDER @('check',(Write-Source reentry ($locks+'lock(a) lock(a) lit[0]')),'--allow-cap=ffi')
    Reject E_RACE_UNLOCK @('check',(Write-Source unlocked ($locks+'unlock(a) lit[0]')),'--allow-cap=ffi')
    Reject E_RACE_UNLOCK @('check',(Write-Source wronglock ($locks+'lock(b) unlock(a) lit[0]')),'--allow-cap=ffi')
    Reject E_RACE_LOCK_HELD @('check',(Write-Source held ($locks+'lock(a) lit[0]')),'--allow-cap=ffi')
    $valid=Write-Source dag ($locks+$order+'lock(a) lock(c) unlock(c) unlock(a) lit[0]')
    $dag=& $rc prove $valid --allow-cap=ffi | ConvertFrom-Json
    Check-Result ($LASTEXITCODE -eq 0 -and $dag.lockset_checks -eq 6) 'valid lock DAG'
    $add=@(0x48,0x8d,0x04,0x11,0xc3)
    $legacy=Write-Archive _ZN4math3addE $add
    $v0=Write-Archive _RNvC4math3add $add
    Check-Program (Write-Source legacy "r4 named cap[ffi] rlib_abi[rust_legacy] rlib[$legacy : math::add : uu:u] $main")
    Check-Program (Write-Source v0 "r4 named cap[ffi] rlib_abi[rust_v0] rlib[$v0 : math::add : uu:u] $main")
    # Phase 6 refuses to select the first of two exported path matches.
    $v0b=Write-Archive _RNvCs123_4math3add $add
    $first=[IO.File]::ReadAllBytes("$pwd/$v0")
    $second=[IO.File]::ReadAllBytes("$pwd/$v0b")
    $both="$dir/two.rlib"
    [IO.File]::WriteAllBytes("$pwd/$both",[byte[]]($first+$second[8..($second.Length-1)]))
    Reject E_RLIB_AMBIGUOUS @('check',(Write-Source ambiguous "r4 named cap[ffi] rlib_abi[rust_v0] rlib[$both : math::add : uu:u] $main"),'--allow-cap=ffi')
    Check-Program (Write-Source exact "r4 named cap[ffi] rlib_abi[rust_v0] rlib[$both : _RNvC4math3add : uu:u] $main")
    # Member header, section data and symbol record. Static storage class is 3.
    $first[68+60+$add.Length+16]=3
    $local="$dir/local.rlib"
    [IO.File]::WriteAllBytes("$pwd/$local",$first)
    Reject E_RLIB_SYMBOL @('check',(Write-Source private "r4 named cap[ffi] rlib_abi[rust_v0] rlib[$local : math::add : uu:u] $main"),'--allow-cap=ffi')
    Reject E_RLIB_ABI @('check',(Write-Source mismatch "r4 named cap[ffi] rlib_abi[rust_v0] rlib[$legacy : math::add : uu:u] $main"),'--allow-cap=ffi')
    Reject E_TV_UNSUPPORTED @('prove','--e2e','examples/p5_ptr_cb.rn','--allow-cap=ffi')
    "PASS phase5 $script:passed"
} finally { Pop-Location }
