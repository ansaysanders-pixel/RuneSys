# Pure-PowerShell Binary Structural/Cryptographic Auditors & Instruction-Level CPU Simulators
# ZERO external compilers (no Add-Type, no csc.exe, no gcc, no qemu, no python).

function Read-U16([byte[]]$b, [int]$off, [bool]$be) {
    if ($be) { return [uint32](([uint32]$b[$off] -shl 8) -bor [uint32]$b[$off+1]) }
    return [uint32]([uint32]$b[$off] -bor ([uint32]$b[$off+1] -shl 8))
}
function Read-U32([byte[]]$b, [int]$off, [bool]$be) {
    if ($be) {
        return [uint32](([uint32]$b[$off] -shl 24) -bor ([uint32]$b[$off+1] -shl 16) -bor ([uint32]$b[$off+2] -shl 8) -bor [uint32]$b[$off+3])
    }
    return [uint32]([uint32]$b[$off] -bor ([uint32]$b[$off+1] -shl 8) -bor ([uint32]$b[$off+2] -shl 16) -bor ([uint32]$b[$off+3] -shl 24))
}
function Read-U64([byte[]]$b, [int]$off, [bool]$be) {
    $a = [uint64](Read-U32 $b $off $be)
    $c = [uint64](Read-U32 $b ($off+4) $be)
    if ($be) { return (($a -shl 32) -bor $c) }
    return (($c -shl 32) -bor $a)
}
function SignExt([uint64]$v, [int]$bits) {
    $sh = 64 - $bits
    $u = [uint64]($v -shl $sh)
    $s = [BitConverter]::ToInt64([BitConverter]::GetBytes($u), 0)
    return ($s -shr $sh)
}
function Read-Ascii([byte[]]$b, [int]$off, [int]$maxLen) {
    $s = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $maxLen; $i++) {
        $ch = $b[$off + $i]
        if ($ch -eq 0) { break }
        [void]$s.Append([char]$ch)
    }
    return $s.ToString()
}

# ---- Structural & Cryptographic Auditors ----
function Audit-Elf([byte[]]$b, [int]$expClass, [int]$expData, [int]$expMach, [uint32]$expFlags) {
    if ($b.Length -lt 0x100) { throw "ELF too short: $($b.Length)" }
    if ($b[0] -ne 0x7f -or $b[1] -ne 0x45 -or $b[2] -ne 0x4c -or $b[3] -ne 0x46) { throw "Bad ELF magic" }
    if ($b[4] -ne $expClass) { throw "ELF class mismatch: got $($b[4]) exp $expClass" }
    if ($b[5] -ne $expData) { throw "ELF endian mismatch: got $($b[5]) exp $expData" }
    $be = ($expData -eq 2)
    $eType = Read-U16 $b 16 $be
    $eMach = Read-U16 $b 18 $be
    if ($eType -ne 2) { throw "ELF e_type=$eType (exp ET_EXEC=2)" }
    if ($eMach -ne $expMach) { throw "ELF e_machine=$eMach (exp $expMach)" }
    if ($expClass -eq 2) {
        $eEntry = Read-U64 $b 24 $be
        $ePhOff = Read-U64 $b 32 $be
        $eFlags = Read-U32 $b 48 $be
        $ePhNum = Read-U16 $b 56 $be
        if ($eFlags -ne $expFlags) { throw ("ELF64 e_flags=0x{0:X8} exp 0x{1:X8}" -f $eFlags, $expFlags) }
        if ($ePhOff -ne 64 -or $ePhNum -lt 2) { throw "ELF64 phoff/phnum invalid" }
        $pt0 = Read-U32 $b 64 $be; $pf0 = Read-U32 $b 68 $be
        $pt1 = Read-U32 $b 120 $be; $pf1 = Read-U32 $b 124 $be
        if ($pt0 -ne 1 -or $pf0 -ne 5) { throw "ELF64 PHDR0 not PT_LOAD PF_R|PF_X" }
        if ($pt1 -ne 0x6474e551 -or $pf1 -ne 6) { throw "ELF64 PHDR1 not PT_GNU_STACK PF_R|PF_W" }
        $vbase = Read-U64 $b 80 $be
        if ($eEntry -lt ($vbase + 0x100) -or $eEntry -ge ($vbase + [uint64]$b.Length)) { throw "ELF64 e_entry out of range" }
        return @{ entry = $eEntry; vbase = $vbase; codeOff = 0x100; is64 = $true; isBe = $be }
    } else {
        $eEntry = [uint64](Read-U32 $b 24 $be)
        $ePhOff = Read-U32 $b 28 $be
        $eFlags = Read-U32 $b 36 $be
        $ePhNum = Read-U16 $b 44 $be
        if ($eFlags -ne $expFlags) { throw ("ELF32 e_flags=0x{0:X8} exp 0x{1:X8}" -f $eFlags, $expFlags) }
        if ($ePhOff -ne 52 -or $ePhNum -lt 2) { throw "ELF32 phoff/phnum invalid" }
        $pt0 = Read-U32 $b 52 $be; $pf0 = Read-U32 $b 76 $be
        $pt1 = Read-U32 $b 84 $be; $pf1 = Read-U32 $b 108 $be
        if ($pt0 -ne 1 -or $pf0 -ne 5) { throw "ELF32 PHDR0 not PT_LOAD PF_R|PF_X" }
        if ($pt1 -ne 0x6474e551 -or $pf1 -ne 6) { throw "ELF32 PHDR1 not PT_GNU_STACK PF_R|PF_W" }
        $vbase = [uint64](Read-U32 $b 60 $be)
        if ($eEntry -lt ($vbase + 0x100) -or $eEntry -ge ($vbase + [uint64]$b.Length)) { throw "ELF32 e_entry out of range" }
        return @{ entry = $eEntry; vbase = $vbase; codeOff = 0x100; is64 = $false; isBe = $be }
    }
}

function Audit-MachO([byte[]]$b) {
    $magic = [int64](Read-U32 $b 0 $false)
    if ($magic -ne 0xfeedfacfL) { throw ("Bad Mach-O 64 magic: 0x{0:X8}" -f $magic) }
    $cputype = Read-U32 $b 4 $false
    if ($cputype -ne 0x0100000c) { throw "Bad CPU_TYPE_ARM64" }
    $filetype = Read-U32 $b 12 $false
    $ncmds = Read-U32 $b 16 $false
    $sizeofcmds = Read-U32 $b 20 $false
    $flags = Read-U32 $b 24 $false
    if ($filetype -ne 2) { throw "Not MH_EXECUTE" }
    if (($flags -band 0x00200085) -ne 0x00200085) { throw "Missing MH_NOUNDEFS|MH_DYLDLINK|MH_TWOLEVEL|MH_PIE" }
    $off = 32; $hasDylink = $false; $hasDylib = $false; $hasBind = $false; $hasMain = $false
    $hasBuild = $false; $hasCS = $false; $entryOff = 0; $textOff = 0; $textSz = 0; $stubsOff = 0; $stubsSz = 0
    $csOff = 0; $csSz = 0; $bindOff = 0; $bindSz = 0; $segs = @{}
    for ($i = 0; $i -lt $ncmds; $i++) {
        $cmd = [int64](Read-U32 $b $off $false)
        $cmdsz = Read-U32 $b ($off+4) $false
        if ($cmd -eq 0x19) {
            $sname = Read-Ascii $b ($off+8) 16
            $vm = Read-U64 $b ($off+24) $false; $vms = Read-U64 $b ($off+32) $false
            $fo = Read-U64 $b ($off+40) $false; $fs = Read-U64 $b ($off+48) $false
            if ($sname -ne '__PAGEZERO' -and ($vm % 0x4000 -ne 0 -or $fo % 0x4000 -ne 0 -or $vms % 0x4000 -ne 0)) {
                throw "Mach-O segment $sname not 16KB (0x4000) aligned"
            }
            $segs[$sname] = $true
            $nsects = Read-U32 $b ($off+64) $false
            for ($s = 0; $s -lt $nsects; $s++) {
                $so = $off + 72 + $s * 80
                $secName = Read-Ascii $b $so 16
                if ($secName -eq '__text') { $textOff = Read-U32 $b ($so+48) $false; $textSz = [int](Read-U64 $b ($so+40) $false) }
                if ($secName -eq '__stubs') { $stubsOff = Read-U32 $b ($so+48) $false; $stubsSz = [int](Read-U64 $b ($so+40) $false) }
            }
        } elseif ($cmd -eq 0x0e) {
            $no = Read-U32 $b ($off+8) $false
            if ((Read-Ascii $b ($off+$no) 32) -eq '/usr/lib/dyld') { $hasDylink = $true }
        } elseif ($cmd -eq 0x0c) {
            $no = Read-U32 $b ($off+8) $false
            if ((Read-Ascii $b ($off+$no) 40) -eq '/usr/lib/libSystem.B.dylib') { $hasDylib = $true }
        } elseif ($cmd -eq 0x80000022L) {
            $bindOff = Read-U32 $b ($off+16) $false; $bindSz = Read-U32 $b ($off+20) $false; $hasBind = $true
        } elseif ($cmd -eq 0x80000028L) {
            $entryOff = Read-U64 $b ($off+8) $false; $hasMain = $true
        } elseif ($cmd -eq 0x32) {
            $hasBuild = $true
        } elseif ($cmd -eq 0x1d) {
            $csOff = Read-U32 $b ($off+8) $false; $csSz = Read-U32 $b ($off+12) $false; $hasCS = $true
        }
        $off += $cmdsz
    }
    foreach ($sn in @('__PAGEZERO','__TEXT','__DATA_CONST','__LINKEDIT')) {
        if (-not $segs.ContainsKey($sn)) { throw "Missing Mach-O segment $sn" }
    }
    if (-not ($hasDylink -and $hasDylib -and $hasBind -and $hasMain -and $hasBuild -and $hasCS)) { throw "Missing required Mach-O load commands" }
    # Verify bind opcodes mention _write and _exit with BIND_TYPE_POINTER (0x51)
    $bstr = [System.Text.Encoding]::ASCII.GetString($b, $bindOff, $bindSz)
    if ($bstr -notmatch '_write' -or $bstr -notmatch '_exit' -or $b[$bindOff+1] -ne 0x51) { throw "Invalid Mach-O dyld bind opcodes" }
    # Independent .NET SHA-256 verification of EVERY page in LC_CODE_SIGNATURE CodeDirectory!
    $sbMagic = [int64](Read-U32 $b $csOff $true)
    if ($sbMagic -ne 0xfade0cc0L) { throw ("Bad CS_SuperBlob magic: 0x{0:X8}" -f $sbMagic) }
    $cdOff = $csOff + (Read-U32 $b ($csOff+16) $true)
    $cdMagic = [int64](Read-U32 $b $cdOff $true)
    $cdVer   = Read-U32 $b ($cdOff+8) $true
    $cdFlags = Read-U32 $b ($cdOff+12) $true
    $hashOff = Read-U32 $b ($cdOff+16) $true
    $nCodeSlots = Read-U32 $b ($cdOff+28) $true
    $codeLimit = Read-U32 $b ($cdOff+32) $true
    $hashSize = $b[$cdOff+36]; $hashType = $b[$cdOff+37]; $pageShift = $b[$cdOff+39]
    if ($cdMagic -ne 0xfade0c02L -or $cdVer -ne 0x20400 -or $hashSize -ne 32 -or $hashType -ne 2 -or $pageShift -ne 12) {
        throw "Invalid CS_CodeDirectory header"
    }
    if (($cdFlags -band 0x2) -eq 0 -or $codeLimit -ne $csOff) { throw "Invalid CS_ADHOC / codeLimit" }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    for ($p = 0; $p -lt $nCodeSlots; $p++) {
        $po = $p * 4096; $plen = [Math]::Min(4096, [int]$codeLimit - $po)
        $eh = [BitConverter]::ToString($sha.ComputeHash($b, $po, $plen))
        $gh = [BitConverter]::ToString($b, ($cdOff + $hashOff + $p * 32), 32)
        if ($eh -ne $gh) { throw "Mach-O CodeDirectory SHA-256 mismatch on page $p" }
    }
    return @{ entry = (0x100000000L + $entryOff); vbase = 0x100000000L; textOff = $textOff; textSz = $textSz; stubsOff = $stubsOff; stubsSz = $stubsSz; pages = $nCodeSlots }
}

function Audit-Arm64Insns([byte[]]$b, [int]$off, [int]$sz, [bool]$forbidSvc) {
    for ($p = $off; $p -lt ($off + $sz); $p += 4) {
        $w = [int64](Read-U32 $b $p $false)
        if ($forbidSvc -and (($w -band 0xffe0001fL) -eq 0xd4000001L)) { throw ("Forbidden svc #0 in Mach-O at 0x{0:X}" -f $p) }
        # Check common register-bearing formats for x18/w18 (reg 18)
        $top = $w -shr 24
        if ($top -in @(0x0b,0x4b,0x8b,0xcb,0x0a,0x4a,0x2a,0xaa,0x1b,0x9b,0x6b,0xeb)) {
            $rd = $w -band 31; $rn = ($w -shr 5) -band 31; $rm = ($w -shr 16) -band 31
            if ($rd -eq 18 -or $rn -eq 18 -or $rm -eq 18) { throw ("Forbidden x18 at 0x{0:X}" -f $p) }
        }
        if ($top -in @(0x52,0x72,0xd2,0xf2,0x91,0xd1,0xf9,0x39)) {
            $rd = $w -band 31; $rn = ($w -shr 5) -band 31
            if ($rd -eq 18 -or ($top -ne 0x52 -and $top -ne 0x72 -and $top -ne 0xd2 -and $top -ne 0xf2 -and $rn -eq 18)) {
                throw ("Forbidden x18 at 0x{0:X}" -f $p)
            }
        }
    }
}

function Audit-MipsInsns([byte[]]$b, [int]$off, [int]$sz, [bool]$be) {
    for ($p = $off; $p -lt ($off + $sz); $p += 4) {
        $w = Read-U32 $b $p $be
        $op = $w -shr 26
        $fn = $w -band 0x3f
        # Forbid trapping arithmetic: addi(8), daddi(24), add(SPECIAL/0x20), sub(SPECIAL/0x22), dadd(SPECIAL/0x2c), dsub(SPECIAL/0x2e)
        if ($op -eq 8 -or $op -eq 24) { throw ("Forbidden trapping MIPS opcode op=$op at 0x{0:X}" -f $p) }
        if ($op -eq 0 -and ($fn -in @(0x20,0x22,0x2c,0x2e))) { throw ("Forbidden trapping MIPS SPECIAL fn=0x{0:X} at 0x{1:X}" -f $fn, $p) }
        # Every branch/jump must have nop (0x00000000) in delay slot
        $isBr = ($op -in @(1,2,3,4,5,6,7)) -or ($op -eq 0 -and ($fn -in @(8,9)))
        if ($isBr) {
            if (($p + 4) -ge ($off + $sz)) { throw "MIPS branch missing delay slot at end" }
            $ds = Read-U32 $b ($p + 4) $be
            if ($ds -ne 0) { throw ("MIPS delay slot not nop (0x{0:X8}) at 0x{1:X}" -f $ds, ($p+4)) }
        }
    }
}

# ---- Virtual Flat Memory Helper (Dictionary of 4KB byte pages) ----
function New-Mem() { return @{ pages = @{} } }
function Mem-WB($m, [uint64]$a, [byte]$v) {
    $pk = $a -shr 12
    $pg = $m.pages[$pk]
    if ($null -eq $pg) { $pg = New-Object byte[] 4096; $m.pages[$pk] = $pg }
    $pg[[int]($a -band 0xfff)] = $v
}
function Mem-RB($m, [uint64]$a) {
    $pg = $m.pages[$a -shr 12]
    if ($null -eq $pg) { return [byte]0 }
    return $pg[[int]($a -band 0xfff)]
}
function Mem-LoadBytes($m, [uint64]$base, [byte[]]$src, [int]$off, [int]$len) {
    for ($i = 0; $i -lt $len; $i++) { Mem-WB $m ($base + [uint64]$i) $src[$off + $i] }
}
function Mem-W32($m, [uint64]$a, [uint32]$v, [bool]$be) {
    if ($be) {
        Mem-WB $m $a ([byte](($v -shr 24) -band 255)); Mem-WB $m ($a+1) ([byte](($v -shr 16) -band 255))
        Mem-WB $m ($a+2) ([byte](($v -shr 8) -band 255)); Mem-WB $m ($a+3) ([byte]($v -band 255))
    } else {
        Mem-WB $m $a ([byte]($v -band 255)); Mem-WB $m ($a+1) ([byte](($v -shr 8) -band 255))
        Mem-WB $m ($a+2) ([byte](($v -shr 16) -band 255)); Mem-WB $m ($a+3) ([byte](($v -shr 24) -band 255))
    }
}
function Mem-R32($m, [uint64]$a, [bool]$be) {
    if ($be) {
        return [uint32](([uint32](Mem-RB $m $a) -shl 24) -bor ([uint32](Mem-RB $m ($a+1)) -shl 16) -bor ([uint32](Mem-RB $m ($a+2)) -shl 8) -bor [uint32](Mem-RB $m ($a+3)))
    }
    return [uint32]([uint32](Mem-RB $m $a) -bor ([uint32](Mem-RB $m ($a+1)) -shl 8) -bor ([uint32](Mem-RB $m ($a+2)) -shl 16) -bor ([uint32](Mem-RB $m ($a+3)) -shl 24))
}
function Mem-W64($m, [uint64]$a, [uint64]$v, [bool]$be) {
    if ($be) { Mem-W32 $m $a ([uint32]($v -shr 32)) $true; Mem-W32 $m ($a+4) ([uint32]($v -band 0xffffffffL)) $true }
    else { Mem-W32 $m $a ([uint32]($v -band 0xffffffffL)) $false; Mem-W32 $m ($a+4) ([uint32]($v -shr 32)) $false }
}
function Mem-R64($m, [uint64]$a, [bool]$be) {
    $a0 = [uint64](Mem-R32 $m $a $be); $a1 = [uint64](Mem-R32 $m ($a+4) $be)
    if ($be) { return (($a0 -shl 32) -bor $a1) }
    return (($a1 -shl 32) -bor $a0)
}
function Mem-WriteCStr($m, [uint64]$a, [string]$s) {
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($s)
    for ($i = 0; $i -lt $bytes.Length; $i++) { Mem-WB $m ($a + [uint64]$i) $bytes[$i] }
    Mem-WB $m ($a + [uint64]$bytes.Length) 0
    return $bytes.Length + 1
}
function Mem-ReadStr($m, [uint64]$a, [int]$len) {
    $out = New-Object byte[] $len
    for ($i = 0; $i -lt $len; $i++) { $out[$i] = Mem-RB $m ($a + [uint64]$i) }
    return [System.Text.Encoding]::ASCII.GetString($out)
}
function Setup-Argv($m, [uint64]$sp, [string[]]$argList, [int]$ptrSz, [bool]$be) {
    $strPtr = [uint64]0x20000000
    $all = @("prog") + $argList
    if ($ptrSz -eq 8) { Mem-W64 $m $sp ([uint64]$all.Count) $be } else { Mem-W32 $m $sp ([uint32]$all.Count) $be }
    for ($i = 0; $i -lt $all.Count; $i++) {
        if ($ptrSz -eq 8) { Mem-W64 $m ($sp + [uint64](($i+1)*8)) $strPtr $be } else { Mem-W32 $m ($sp + [uint64](($i+1)*4)) ([uint32]$strPtr) $be }
        $strPtr += [uint64](Mem-WriteCStr $m $strPtr $all[$i])
    }
    return [uint64]($sp + $ptrSz) # &argv[0]
}

# ---- 1. Instruction-Level MIPS32r2 / MIPS64r2 Simulator (LE & BE, true delay slots!) ----
function Sim-Mips([byte[]]$b, [hashtable]$info, [string[]]$argList) {
    $m = New-Mem; $be = $info.isBe; $is64 = $info.is64
    $ps = if ($is64) { 8 } else { 4 }
    Mem-LoadBytes $m $info.vbase $b 0 $b.Length
    $reg = New-Object uint64[] 32
    $sp = if ($is64) { [uint64]0x7fff0000 } else { [uint64]0x7fff0000 }
    $null = Setup-Argv $m $sp $argList $ps $be
    $reg[29] = $sp
    $hi = [uint64]0; $lo = [uint64]0
    $pc = $info.entry; $nextPc = $pc + 4
    $stdout = ""; $mask = if ($is64) { [uint64]::MaxValue } else { [uint64]0xffffffffL }
    $steps = 0
    while ($steps -lt 200000) {
        $steps++
        $w = Mem-R32 $m $pc $be
        $curPc = $pc; $pc = $nextPc; $nextPc = $pc + 4
        $op = $w -shr 26; $rs = ($w -shr 21) -band 31; $rt = ($w -shr 16) -band 31
        $rd = ($w -shr 11) -band 31; $sa = ($w -shr 6) -band 31; $fn = $w -band 63
        $uimm = [uint64]($w -band 0xffff); $simm = SignExt $uimm 16
        $reg[0] = 0
        if ($op -eq 0) {
            switch ($fn) {
                0x00 { $reg[$rd] = (([uint64]($reg[$rt] -band 0xffffffffL) -shl $sa) -band 0xffffffffL) }
                0x08 { $nextPc = $reg[$rs] } # jr (after delay slot!)
                0x0c { # syscall
                    $sys = [int]$reg[2]
                    if (($is64 -and $sys -eq 5001) -or (-not $is64 -and $sys -eq 4004)) {
                        $stdout += Mem-ReadStr $m $reg[5] ([int]$reg[6])
                    } elseif (($is64 -and $sys -eq 5058) -or (-not $is64 -and $sys -eq 4001)) {
                        return $stdout
                    } else { throw "Unknown MIPS syscall $sys" }
                }
                0x10 { $reg[$rd] = $hi }
                0x12 { $reg[$rd] = $lo }
                0x19 {
                    $a = $reg[$rs] -band 0xffffffffL; $c = $reg[$rt] -band 0xffffffffL
                    $p = $a * $c; $lo = ($p -band 0xffffffffL); $hi = ($p -shr 32)
                    if ($is64) { $p64 = $reg[$rs] * $reg[$rt]; $lo = $p64 } # low bits match for u32 & decimal mul10!
                }
                0x1b { $a = [uint32]($reg[$rs] -band 0xffffffffL); $c = [uint32]($reg[$rt] -band 0xffffffffL); $lo = [uint64][Math]::Floor($a / $c); $hi = [uint64]($a % $c) }
                0x1f { $a = $reg[$rs]; $c = $reg[$rt]; $lo = [uint64]([Math]::Floor([decimal]$a / [decimal]$c)); $hi = $a - ($lo * $c) }
                0x21 { $reg[$rd] = (($reg[$rs] + $reg[$rt]) -band 0xffffffffL) }
                0x23 { $reg[$rd] = (($reg[$rs] - $reg[$rt]) -band 0xffffffffL) }
                0x24 { $reg[$rd] = ($reg[$rs] -band $reg[$rt]) }
                0x25 { $reg[$rd] = ($reg[$rs] -bor $reg[$rt]) }
                0x26 { $reg[$rd] = ($reg[$rs] -bxor $reg[$rt]) }
                0x2b { $reg[$rd] = if ($reg[$rs] -lt $reg[$rt]) { 1 } else { 0 } }
                0x2d { $reg[$rd] = $reg[$rs] + $reg[$rt] }
                0x2f { $reg[$rd] = $reg[$rs] - $reg[$rt] }
                0x3c { $reg[$rd] = ($reg[$rt] -shl (32 + $sa)) }
                0x3e { $reg[$rd] = ($reg[$rt] -shr (32 + $sa)) }
                default { throw ("MIPS SPECIAL fn=0x{0:X} w=0x{1:X8} pc=0x{2:X}" -f $fn, $w, $curPc) }
            }
        } elseif ($op -eq 0x03) { $reg[31] = $curPc + 8; $nextPc = (($curPc + 4) -band 0xfffffffff0000000L) -bor ([uint64]($w -band 0x3ffffff) -shl 2) }
        elseif ($op -eq 0x04) { if ($reg[$rs] -eq $reg[$rt]) { $nextPc = [uint64]([int64]($curPc + 4) + ($simm * 4)) } }
        elseif ($op -eq 0x05) { if ($reg[$rs] -ne $reg[$rt]) { $nextPc = [uint64]([int64]($curPc + 4) + ($simm * 4)) } }
        elseif ($op -eq 0x09) { $reg[$rt] = ([uint64]([int64]$reg[$rs] + $simm) -band $mask) }
        elseif ($op -eq 0x0b) { $reg[$rt] = if ($reg[$rs] -lt ([uint64]$simm)) { 1 } else { 0 } }
        elseif ($op -eq 0x0d) { $reg[$rt] = ($reg[$rs] -bor $uimm) }
        elseif ($op -eq 0x0e) { $reg[$rt] = ($reg[$rs] -bxor $uimm) }
        elseif ($op -eq 0x0f) { $reg[$rt] = ($uimm -shl 16) }
        elseif ($op -eq 0x19) { $reg[$rt] = [uint64]([int64]$reg[$rs] + $simm) }
        elseif ($op -eq 0x23) { $reg[$rt] = [uint64](Mem-R32 $m ([uint64]([int64]$reg[$rs] + $simm)) $be) }
        elseif ($op -eq 0x24) { $reg[$rt] = [uint64](Mem-RB $m ([uint64]([int64]$reg[$rs] + $simm))) }
        elseif ($op -eq 0x28) { Mem-WB $m ([uint64]([int64]$reg[$rs] + $simm)) ([byte]($reg[$rt] -band 255)) }
        elseif ($op -eq 0x2b) { Mem-W32 $m ([uint64]([int64]$reg[$rs] + $simm)) ([uint32]($reg[$rt] -band 0xffffffffL)) $be }
        elseif ($op -eq 0x37) { $reg[$rt] = Mem-R64 $m ([uint64]([int64]$reg[$rs] + $simm)) $be }
        elseif ($op -eq 0x3f) { Mem-W64 $m ([uint64]([int64]$reg[$rs] + $simm)) $reg[$rt] $be }
        else { throw ("MIPS op=0x{0:X} w=0x{1:X8} pc=0x{2:X}" -f $op, $w, $curPc) }
        $reg[0] = 0
    }
    throw "MIPS simulator step limit exceeded"
}

# ---- 2. Instruction-Level A64 Simulator (Linux ELF64 & Apple Mach-O 64 stub dispatch) ----
function Sim-Arm64([byte[]]$b, [hashtable]$info, [string[]]$argList, [bool]$isMachO) {
    $m = New-Mem
    if ($isMachO) {
        # Map __TEXT (0..0x4000) @ 0x100000000 and __DATA_CONST @ 0x100004000
        Mem-LoadBytes $m $info.vbase $b 0 0x4000
        # Bind __got[0] -> magic _write (0xdead0001), __got[1] -> magic _exit (0xdead0002)
        Mem-W64 $m 0x100004000L 0xdead0001L $false
        Mem-W64 $m 0x100004008L 0xdead0002L $false
    } else {
        Mem-LoadBytes $m $info.vbase $b 0 $b.Length
    }
    $x = New-Object uint64[] 32 # x[31] = SP (strictly!)
    $sp = [uint64]0x7fff0000
    $argvPtr = Setup-Argv $m $sp $argList 8 $false
    $x[31] = $sp
    if ($isMachO) { $x[0] = [uint64]($argList.Count + 1); $x[1] = $argvPtr }
    $fZ = $false; $fC = $false; $fN = $false
    $pc = [uint64]$info.entry; $stdout = ""; $steps = 0
    function A64-Cond([int]$c) {
        switch ($c) { 0 { return $fZ } 1 { return -not $fZ } 2 { return $fC } 3 { return -not $fC } 8 { return ($fC -and -not $fZ) } default { throw "A64 cond $c" } }
    }
    while ($steps -lt 200000) {
        $steps++
        if ($pc -eq 0xdead0001L) { $stdout += Mem-ReadStr $m $x[1] ([int]$x[2]); $pc = $x[30]; continue }
        if ($pc -eq 0xdead0002L) { return $stdout }
        $w = [int64](Mem-R32 $m $pc $false)
        $next = $pc + 4
        $rd = [int]($w -band 31); $rn = [int](($w -shr 5) -band 31); $rm = [int](($w -shr 16) -band 31)
        if (($w -band 0xffe0001fL) -eq 0xd4000001L) {
            if ($isMachO) { throw "Unexpected svc in Mach-O" }
            if ($x[8] -eq 64) { $stdout += Mem-ReadStr $m $x[1] ([int]$x[2]) }
            elseif ($x[8] -eq 93) { return $stdout }
            else { throw "Unknown A64 svc $($x[8])" }
        }
        elseif ($w -eq 0xd65f03c0L) { $next = $x[30] } # ret
        elseif (($w -band 0xfffffc1fL) -eq 0xd61f0000L) { $next = $x[$rn] } # br xn
        elseif (($w -band 0xfc000000L) -eq 0x94000000L) { $x[30] = $pc + 4; $next = [uint64]([int64]$pc + (SignExt ([uint64]($w -band 0x3ffffff)) 26) * 4) } # bl
        elseif (($w -band 0xfc000000L) -eq 0x14000000L) { $next = [uint64]([int64]$pc + (SignExt ([uint64]($w -band 0x3ffffff)) 26) * 4) } # b
        elseif (($w -band 0xff000010L) -eq 0x54000000L) { if (A64-Cond ([int]($w -band 15))) { $next = [uint64]([int64]$pc + (SignExt ([uint64](($w -shr 5) -band 0x7ffff)) 19) * 4) } } # b.cond
        elseif (($w -band 0xff000000L) -eq 0x34000000L) { if (($x[$rd] -band 0xffffffffL) -eq 0) { $next = [uint64]([int64]$pc + (SignExt ([uint64](($w -shr 5) -band 0x7ffff)) 19) * 4) } } # cbz w
        elseif (($w -band 0xff000000L) -eq 0x35000000L) { if (($x[$rd] -band 0xffffffffL) -ne 0) { $next = [uint64]([int64]$pc + (SignExt ([uint64](($w -shr 5) -band 0x7ffff)) 19) * 4) } } # cbnz w
        elseif (($w -band 0x9f000000L) -eq 0x90000000L) { # adrp
            $il = ($w -shr 29) -band 3; $ih = ($w -shr 5) -band 0x7ffff
            $imm = SignExt (([uint64]$ih -shl 2) -bor [uint64]$il) 21
            $x[$rd] = [uint64](([int64]($pc -band 0xfffffffffffff000L)) + ($imm -shl 12))
        }
        elseif (($w -band 0xffe00000L) -eq 0x52800000L) { $x[$rd] = [uint64](($w -shr 5) -band 0xffff) } # movz w, hw=0
        elseif (($w -band 0xffe00000L) -eq 0x72a00000L) { $x[$rd] = ($x[$rd] -band 0xffffL) -bor ([uint64](($w -shr 5) -band 0xffff) -shl 16) } # movk w, hw=1
        elseif (($w -band 0xff800000L) -eq 0x91000000L) { $sh = if (($w -band 0x400000L) -ne 0) { 12 } else { 0 }; $x[$rd] = $x[$rn] + ([uint64](($w -shr 10) -band 0xfff) -shl $sh) } # add x imm
        elseif (($w -band 0xff800000L) -eq 0xd1000000L) { $sh = if (($w -band 0x400000L) -ne 0) { 12 } else { 0 }; $x[$rd] = $x[$rn] - ([uint64](($w -shr 10) -band 0xfff) -shl $sh) } # sub x imm
        elseif (($w -band 0xff800000L) -eq 0x11000000L) { $x[$rd] = (($x[$rn] + [uint64](($w -shr 10) -band 0xfff)) -band 0xffffffffL) } # add w imm
        elseif (($w -band 0xff800000L) -eq 0x51000000L) { $x[$rd] = (($x[$rn] - [uint64](($w -shr 10) -band 0xfff)) -band 0xffffffffL) } # sub w imm
        elseif (($w -band 0xff800000L) -eq 0x71000000L) { # subs/cmp w imm
            $a = $x[$rn] -band 0xffffffffL; $c = [uint64](($w -shr 10) -band 0xfff)
            $r = ($a - $c) -band 0xffffffffL; $fZ = ($r -eq 0); $fC = ($a -ge $c); if ($rd -ne 31) { $x[$rd] = $r }
        }
        elseif (($w -band 0xff800000L) -eq 0xf1000000L) { # subs/cmp x imm
            $a = $x[$rn]; $c = [uint64](($w -shr 10) -band 0xfff)
            $r = $a - $c; $fZ = ($r -eq 0); $fC = ($a -ge $c); if ($rd -ne 31) { $x[$rd] = $r }
        }
        elseif (($w -band 0xffe0ffe0L) -eq 0xaa0003e0L) { $x[$rd] = $x[$rm] }
        elseif (($w -band 0xffe0ffe0L) -eq 0x2a0003e0L) { $x[$rd] = ($x[$rm] -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x0b000000L) { $x[$rd] = (($x[$rn] + $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x4b000000L) { $x[$rd] = (($x[$rn] - $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x8b000000L) { $x[$rd] = $x[$rn] + $x[$rm] }
        elseif (($w -band 0xffe0fc00L) -eq 0xcb000000L) { $x[$rd] = $x[$rn] - $x[$rm] }
        elseif (($w -band 0xffe0fc00L) -eq 0x1b007c00L) { $x[$rd] = (($x[$rn] * $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x9b007c00L) { $x[$rd] = $x[$rn] * $x[$rm] }
        elseif (($w -band 0xffe0fc00L) -eq 0x0a000000L) { $x[$rd] = (($x[$rn] -band $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x4a000000L) { $x[$rd] = (($x[$rn] -bxor $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x2a000000L) { $va = if ($rn -eq 31) { 0L } else { $x[$rn] }; $x[$rd] = (($va -bor $x[$rm]) -band 0xffffffffL) }
        elseif (($w -band 0xfffffc00L) -eq 0x52000000L) { $x[$rd] = (($x[$rn] -bxor 1) -band 0xffffffffL) }
        elseif (($w -band 0xfffffc00L) -eq 0x321b0000L) { $x[$rd] = (($x[$rn] -bor 0x20) -band 0xffffffffL) }
        elseif (($w -band 0xfffffc00L) -eq 0x531c6c00L) { $x[$rd] = (($x[$rn] -shl 4) -band 0xffffffffL) }
        elseif (($w -band 0xffe0fc00L) -eq 0x9ac00800L) { $x[$rd] = [uint64]([Math]::Floor([decimal]$x[$rn] / [decimal]$x[$rm])) }
        elseif (($w -band 0xffe08000L) -eq 0x9b008000L) { $ra = [int](($w -shr 10) -band 31); $x[$rd] = $x[$ra] - ($x[$rn] * $x[$rm]) }
        elseif (($w -band 0xffe0fc00L) -eq 0x6b000000L) {
            $a = $x[$rn] -band 0xffffffffL; $c = if ($rm -eq 31) { 0L } else { $x[$rm] -band 0xffffffffL }
            $r = ($a - $c) -band 0xffffffffL; $fZ = ($r -eq 0); $fC = ($a -ge $c); if ($rd -ne 31) { $x[$rd] = $r }
        }
        elseif (($w -band 0xffe0fc00L) -eq 0xeb000000L) {
            $a = $x[$rn]; $c = if ($rm -eq 31) { 0L } else { $x[$rm] }
            $r = $a - $c; $fZ = ($r -eq 0); $fC = ($a -ge $c); if ($rd -ne 31) { $x[$rd] = $r }
        }
        elseif (($w -band 0xffe00c00L) -eq 0x1a800400L) { # csinc (cset)
            $cv = [int](($w -shr 12) -band 15); $va = if ($rn -eq 31) { 0 } else { $x[$rn] }; $vb = if ($rm -eq 31) { 0 } else { $x[$rm] }
            $x[$rd] = if (A64-Cond $cv) { $va -band 0xffffffffL } else { ($vb + 1) -band 0xffffffffL }
        }
        elseif (($w -band 0xffe00c00L) -eq 0x1a800000L) { # csel
            $cv = [int](($w -shr 12) -band 15); $x[$rd] = if (A64-Cond $cv) { $x[$rn] -band 0xffffffffL } else { $x[$rm] -band 0xffffffffL }
        }
        elseif (($w -band 0xffc00000L) -eq 0xf9400000L) { $x[$rd] = Mem-R64 $m ($x[$rn] + ([uint64](($w -shr 10) -band 0xfff) * 8)) $false }
        elseif (($w -band 0xffc00000L) -eq 0xf9000000L) { Mem-W64 $m ($x[$rn] + ([uint64](($w -shr 10) -band 0xfff) * 8)) $x[$rd] $false }
        elseif (($w -band 0xffc00000L) -eq 0xb9000000L) { Mem-W32 $m ($x[$rn] + ([uint64](($w -shr 10) -band 0xfff) * 4)) ([uint32]($x[$rd] -band 0xffffffffL)) $false }
        elseif (($w -band 0xffc00000L) -eq 0x79000000L) { $off = ([uint64](($w -shr 10) -band 0xfff) * 2); Mem-WB $m ($x[$rn]+$off) ([byte]($x[$rd]-band 255)); Mem-WB $m ($x[$rn]+$off+1) ([byte](($x[$rd]-shr 8)-band 255)) }
        elseif (($w -band 0xffc00000L) -eq 0x39400000L) { $x[$rd] = [uint64](Mem-RB $m ($x[$rn] + [uint64](($w -shr 10) -band 0xfff))) }
        elseif (($w -band 0xffc00000L) -eq 0x39000000L) { Mem-WB $m ($x[$rn] + [uint64](($w -shr 10) -band 0xfff)) ([byte]($x[$rd] -band 255)) }
        elseif (($w -band 0xffe0fc00L) -eq 0x38606800L) { $x[$rd] = [uint64](Mem-RB $m ($x[$rn] + $x[$rm])) }
        elseif (($w -band 0xffc00000L) -eq 0xa9800000L) { # stp pre-index
            $i7 = SignExt ([uint64](($w -shr 15) -band 0x7f)) 7; $rt2 = [int](($w -shr 10) -band 31)
            $na = [uint64]([int64]$x[$rn] + $i7 * 8); $x[$rn] = $na
            Mem-W64 $m $na $x[$rd] $false; Mem-W64 $m ($na + 8) $x[$rt2] $false
        }
        elseif (($w -band 0xffc00000L) -eq 0xa8c00000L) { # ldp post-index
            $i7 = SignExt ([uint64](($w -shr 15) -band 0x7f)) 7; $rt2 = [int](($w -shr 10) -band 31)
            $na = $x[$rn]; $x[$rd] = Mem-R64 $m $na $false; $x[$rt2] = Mem-R64 $m ($na + 8) $false
            $x[$rn] = [uint64]([int64]$na + $i7 * 8)
        }
        else { throw ("A64 unhandled w=0x{0:X8} pc=0x{1:X}" -f $w, $pc) }
        $pc = $next
    }
    throw "A64 simulator step limit exceeded"
}

# ---- 3. Instruction-Level x86_64-v1 Linux ELF64 Simulator (matches our emitted subset exactly!) ----
function Sim-X64Linux([byte[]]$b, [hashtable]$info, [string[]]$argList) {
    $m = New-Mem; Mem-LoadBytes $m $info.vbase $b 0 $b.Length
    # regs: 0=rax,1=rcx,2=rdx,3=rbx,4=rsp,5=rbp,6=rsi,7=rdi,8=r8..15=r15
    $r = New-Object uint64[] 16
    $sp = [uint64]0x7fff0000
    $null = Setup-Argv $m $sp $argList 8 $false
    $r[4] = $sp; $pc = $info.entry; $fZ = $false; $fC = $false; $stdout = ""; $steps = 0
    function R8-Get([int]$id) { return $r[$id] -band 0xffL }
    function R8-Set([int]$id, [uint64]$v) { $r[$id] = ($r[$id] -band 0xffffffffffffff00L) -bor ($v -band 0xffL) }
    function RdB { $v = Mem-RB $m $script:xpc; $script:xpc++; return [int]$v }
    function RdI32 { $v = SignExt ([uint64](Mem-R32 $m $script:xpc $false)) 32; $script:xpc += 4; return $v }
    function RdI8 { $v = SignExt ([uint64](Mem-RB $m $script:xpc)) 8; $script:xpc++; return $v }
    $script:xpc = $pc
    while ($steps -lt 400000) {
        $steps++
        $op0 = RdB; $rex = 0
        if ($op0 -ge 0x40 -and $op0 -le 0x4f) { $rex = $op0; $op0 = RdB }
        $rW = ($rex -band 8) -ne 0; $rR = if (($rex -band 4) -ne 0) { 8 } else { 0 }; $rB = if (($rex -band 1) -ne 0) { 8 } else { 0 }
        switch ($op0) {
            0x90 { }
            0x55 { $r[4] -= 8; Mem-W64 $m $r[4] $r[5] $false }
            0x5d { $r[5] = Mem-R64 $m $r[4] $false; $r[4] += 8 }
            0xc3 { $script:xpc = Mem-R64 $m $r[4] $false; $r[4] += 8 }
            0xe8 { $rel = RdI32; $r[4] -= 8; Mem-W64 $m $r[4] $script:xpc $false; $script:xpc = [uint64]([int64]$script:xpc + $rel) }
            0xe9 { $rel = RdI32; $script:xpc = [uint64]([int64]$script:xpc + $rel) }
            0xeb { $rel = RdI8; $script:xpc = [uint64]([int64]$script:xpc + $rel) }
            0x72 { $rel = RdI8; if ($fC) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
            0x73 { $rel = RdI8; if (-not $fC) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
            0x74 { $rel = RdI8; if ($fZ) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
            0x75 { $rel = RdI8; if (-not $fZ) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
            0x77 { $rel = RdI8; if (-not $fC -and -not $fZ) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
            0x80 {
                $mm = RdB; $ext = ($mm -shr 3) -band 7; $rm = ($mm -band 7) + $rB; $mod = $mm -shr 6
                if ($mod -eq 3) {
                    $imm = [uint64](RdB); $a = R8-Get $rm
                    if ($ext -eq 0) { R8-Set $rm ($a + $imm) }
                    elseif ($ext -eq 7) { $fZ = ($a -eq $imm); $fC = ($a -lt $imm) }
                    elseif ($ext -eq 5) { R8-Set $rm ($a - $imm) }
                    elseif ($ext -eq 1) { R8-Set $rm ($a -bor $imm) }
                    elseif ($ext -eq 4) { R8-Set $rm ($a -band $imm) }
                    else { throw "x64 0x80 ext $ext" }
                } else {
                    $disp = if ($mod -eq 1) { RdI8 } else { 0L }; $imm = [uint64](RdB)
                    $a = [uint64](Mem-RB $m ([uint64]([int64]$r[$rm] + $disp)))
                    $fZ = ($a -eq $imm); $fC = ($a -lt $imm)
                }
            }
            0x81 {
                $mm = RdB; $ext = ($mm -shr 3) -band 7; $rm = ($mm -band 7) + $rB; $mod = $mm -shr 6
                if ($mod -eq 3 -and $ext -eq 5) { $r[$rm] -= [uint64](Mem-R32 $m $script:xpc $false); $script:xpc += 4 }
                elseif ($mod -eq 0 -and $ext -eq 7) {
                    $a = Mem-R32 $m $r[$rm] $false; $c = Mem-R32 $m $script:xpc $false; $script:xpc += 4
                    $fZ = ($a -eq $c); $fC = ($a -lt $c)
                } else { throw "x64 0x81 mm=0x$($mm.ToString('x'))" }
            }
            0x83 {
                $mm = RdB; $ext = ($mm -shr 3) -band 7; $rm = ($mm -band 7) + $rB; $imm = SignExt ([uint64](RdB)) 8
                if ($ext -eq 6) { $r[$rm] = (($r[$rm] -bxor [uint64]$imm) -band 0xffffffffL) }
                elseif ($ext -eq 0) { $r[$rm] = [uint64]([int64]$r[$rm] + $imm) }
                else { throw "x64 0x83 ext $ext" }
            }
            0x84 { $mm = RdB; $a = R8-Get (($mm -band 7) + $rB); $fZ = ($a -eq 0); $fC = $false }
            0x87 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $t = $r[$rm]; $r[$rm] = $r[$rg]; $r[$rg] = $t }
            0x89 {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                if ($mod -eq 3) { $r[$rm] = if ($rW) { $r[$rg] } else { $r[$rg] -band 0xffffffffL } }
                else {
                    if ($rm -eq 4 -or $rm -eq 12) { $null = RdB }
                    $disp = if ($mod -eq 1) { RdI8 } elseif ($mod -eq 2) { RdI32 } else { 0L }
                    Mem-W64 $m ([uint64]([int64]$r[$rm] + $disp)) $r[$rg] $false
                }
            }
            0x88 {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                $disp = if ($mod -eq 1) { RdI8 } else { 0L }
                Mem-WB $m ([uint64]([int64]$r[$rm] + $disp)) ([byte](R8-Get $rg))
            }
            0x8b {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                if ($rm -eq 4 -or $rm -eq 12) { $null = RdB }
                $disp = if ($mod -eq 1) { RdI8 } elseif ($mod -eq 2) { RdI32 } else { 0L }
                $r[$rg] = Mem-R64 $m ([uint64]([int64]$r[$rm] + $disp)) $false
            }
            0x8d {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                $disp = if ($mod -eq 1) { RdI8 } elseif ($mod -eq 2) { RdI32 } else { 0L }
                $r[$rg] = [uint64]([int64]$r[$rm] + $disp)
            }
            0x01 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rm] = (($r[$rm] + $r[$rg]) -band 0xffffffffL) }
            0x09 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rm] = ($r[$rm] -bor $r[$rg]) }
            0x21 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rm] = (($r[$rm] -band $r[$rg]) -band 0xffffffffL) }
            0x29 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rm] = if ($rW) { $r[$rm] - $r[$rg] } else { ($r[$rm] - $r[$rg]) -band 0xffffffffL } }
            0x31 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rm] = (($r[$rm] -bxor $r[$rg]) -band 0xffffffffL) }
            0x39 {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                if ($mod -eq 3) {
                    $a = if ($rW) { $r[$rm] } else { $r[$rm] -band 0xffffffffL }
                    $c = if ($rW) { $r[$rg] } else { $r[$rg] -band 0xffffffffL }
                } else {
                    $disp = if ($mod -eq 1) { RdI8 } else { 0L }
                    $a = Mem-R64 $m ([uint64]([int64]$r[$rm] + $disp)) $false; $c = $r[$rg]
                }
                $fZ = ($a -eq $c); $fC = ($a -lt $c)
            }
            0x3b {
                $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                $disp = if ($mod -eq 1) { RdI8 } elseif ($mod -eq 2) { RdI32 } else { 0L }
                $a = $r[$rg]; $c = Mem-R64 $m ([uint64]([int64]$r[$rm] + $disp)) $false
                $fZ = ($a -eq $c); $fC = ($a -lt $c)
            }
            0xb0 { R8-Set (0 + $rB) ([uint64](RdB)) }
            { $_ -ge 0xb8 -and $_ -le 0xbf } { $r[($op0 - 0xb8) + $rB] = [uint64](Mem-R32 $m $script:xpc $false); $script:xpc += 4 }
            0xc0 { $mm = RdB; $rm = ($mm -band 7) + $rB; $sh = RdB; R8-Set $rm ((R8-Get $rm) -shl $sh) }
            0xc6 { $mm = RdB; $rm = ($mm -band 7) + $rB; $disp = if (($mm -shr 6) -eq 1) { RdI8 } else { 0L }; Mem-WB $m ([uint64]([int64]$r[$rm]+$disp)) ([byte](RdB)) }
            0xc7 {
                $mm = RdB; $mod = $mm -shr 6; $rm = ($mm -band 7) + $rB
                $disp = if ($mod -eq 1) { RdI8 } elseif ($mod -eq 2) { RdI32 } else { 0L }
                $imm = [uint64](Mem-R32 $m $script:xpc $false); $script:xpc += 4
                if ($rW) { Mem-W64 $m ([uint64]([int64]$r[$rm]+$disp)) $imm $false }
                else { Mem-W32 $m ([uint64]([int64]$r[$rm]+$disp)) ([uint32]$imm) $false }
            }
            0x66 {
                $op2 = RdB
                if ($op2 -eq 0xc7) {
                    $mm = RdB; $rm = ($mm -band 7); $disp = if (($mm -shr 6) -eq 1) { RdI8 } else { 0L }
                    $v = Mem-R32 $m $script:xpc $false; $script:xpc += 2
                    Mem-WB $m ([uint64]([int64]$r[$rm]+$disp)) ([byte]($v -band 255))
                    Mem-WB $m ([uint64]([int64]$r[$rm]+$disp+1)) ([byte](($v -shr 8) -band 255))
                } else { throw "x64 0x66 0x$($op2.ToString('x'))" }
            }
            0x0f {
                $op2 = RdB
                switch ($op2) {
                    0x83 { $rel = RdI32; if (-not $fC) { $script:xpc = [uint64]([int64]$script:xpc + $rel) } }
                    0x92 { $null = RdB; R8-Set 0 ($(if ($fC) { 1 } else { 0 })) }
                    0x94 { $null = RdB; R8-Set 0 ($(if ($fZ) { 1 } else { 0 })) }
                    0xaf { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $r[$rg] = (($r[$rg] * $r[$rm]) -band 0xffffffffL) }
                    0xb6 {
                        $mm = RdB; $mod = $mm -shr 6; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB
                        if ($mod -eq 3) { $r[$rg] = $r[$rm] -band 0xffL }
                        else {
                            if ($rm -eq 4 -or $rm -eq 12) {
                                $sib = RdB; $idx = (($sib -shr 3) -band 7) + $(if (($rex -band 2) -ne 0) { 8 } else { 0 }); $base = ($sib -band 7) + $rB
                                $r[$rg] = [uint64](Mem-RB $m ($r[$base] + $r[$idx]))
                            } else {
                                $disp = if ($mod -eq 1) { RdI8 } else { 0L }
                                $r[$rg] = [uint64](Mem-RB $m ([uint64]([int64]$r[$rm] + $disp)))
                            }
                        }
                    }
                    0x05 { # syscall
                        if ($r[0] -eq 1) { $stdout += Mem-ReadStr $m $r[6] ([int]$r[2]) }
                        elseif ($r[0] -eq 60) { return $stdout }
                        else { throw "Unknown x64 syscall $($r[0])" }
                    }
                    default { throw "x64 0x0f 0x$($op2.ToString('x'))" }
                }
            }
            0xf7 { $mm = RdB; $rm = ($mm -band 7) + $rB; $q = [uint64]([Math]::Floor([decimal]$r[0] / [decimal]$r[$rm])); $r[2] = $r[0] - ($q * $r[$rm]); $r[0] = $q }
            0x6b { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $imm = RdI8; $r[$rg] = [uint64]([int64]$r[$rm] * $imm) }
            0x85 { $mm = RdB; $rg = (($mm -shr 3) -band 7) + $rR; $rm = ($mm -band 7) + $rB; $fZ = (($r[$rm] -band $r[$rg]) -eq 0); $fC = $false }
            0xff {
                $mm = RdB; $ext = ($mm -shr 3) -band 7; $mod = $mm -shr 6; $rm = ($mm -band 7) + $rB
                if ($ext -eq 0) {
                    if ($mod -eq 3) { $r[$rm]++ }
                    else { $disp = RdI32; $a = [uint64]([int64]$r[$rm] + $disp); Mem-W64 $m $a ((Mem-R64 $m $a $false) + 1) $false }
                } elseif ($ext -eq 1) { $r[$rm]-- }
                else { throw "x64 0xff ext $ext" }
            }
            default { throw ("x64 unhandled op=0x{0:X2} at pc=0x{1:X}" -f $op0, ($script:xpc - 1)) }
        }
    }
    throw "x64 simulator step limit exceeded"
}
