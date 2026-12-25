# Inspect PE32+ CodeView RSDS Debug Directory and decode companion MSF 7.00 PDB
# (Stream Directory, Module Stream S[9] S_GPROC32 symbols, C13 DEBUG_S_STRINGTABLE & DEBUG_S_LINES).
param(
    [Parameter(Mandatory = $true)]
    [string]$Exe,
    [string]$Pdb = ''
)

$ErrorActionPreference = 'Stop'
$exeFull = (Resolve-Path -LiteralPath $Exe).Path
if (-not $Pdb) {
    $Pdb = "$exeFull.pdb"
}
if (-not (Test-Path -LiteralPath $Pdb)) {
    throw "Companion PDB not found: $Pdb"
}
$pdbFull = (Resolve-Path -LiteralPath $Pdb).Path

$eb = [IO.File]::ReadAllBytes($exeFull)
$peOff = [BitConverter]::ToInt32($eb, 0x3C)
$optOff = $peOff + 24
$magic = [BitConverter]::ToUInt16($eb, $optOff)
if ($magic -ne 0x20B) { throw "Not PE32+: $exeFull" }
$numSec = [BitConverter]::ToUInt16($eb, $peOff + 6)
$optSz = [BitConverter]::ToUInt16($eb, $peOff + 20)
$secOff = $optOff + $optSz

$rvaToOff = {
    param([uint32]$rva)
    for ($i = 0; $i -lt $numSec; $i++) {
        $s = $secOff + $i * 40
        $va = [BitConverter]::ToUInt32($eb, $s + 12)
        $vs = [BitConverter]::ToUInt32($eb, $s + 8)
        $raw = [BitConverter]::ToUInt32($eb, $s + 20)
        $rsz = [BitConverter]::ToUInt32($eb, $s + 16)
        $span = [Math]::Max($vs, $rsz)
        if ($rva -ge $va -and $rva -lt ($va + $span)) {
            return [int]($raw + ($rva - $va))
        }
    }
    throw "Unmapped RVA $rva in $exeFull"
}

$dbgRva = [BitConverter]::ToUInt32($eb, $optOff + 160)
$dbgSize = [BitConverter]::ToUInt32($eb, $optOff + 164)
if ($dbgRva -eq 0 -or $dbgSize -lt 28) {
    throw "Missing PE32+ Debug Directory in $exeFull (rva=$dbgRva size=$dbgSize)"
}

$dirOff = & $rvaToOff $dbgRva
$entries = [int]($dbgSize / 28)
$cvSig = ''
$guidStr = ''
$age = 0
$pdbName = ''
for ($i = 0; $i -lt $entries; $i++) {
    $eo = $dirOff + $i * 28
    $type = [BitConverter]::ToUInt32($eb, $eo + 12)
    $rawPtr = [BitConverter]::ToUInt32($eb, $eo + 24)
    $rawSz = [BitConverter]::ToUInt32($eb, $eo + 16)
    if ($type -eq 2 -and $rawSz -ge 24 -and $rawPtr -gt 0 -and ($rawPtr + 24) -le $eb.Length) {
        $cvSig = [Text.Encoding]::ASCII.GetString($eb, [int]$rawPtr, 4)
        if ($cvSig -eq 'RSDS') {
            $gBytes = New-Object byte[] 16
            [Array]::Copy($eb, [int]$rawPtr + 4, $gBytes, 0, 16)
            $guidStr = ([Guid]::new($gBytes)).ToString().ToUpperInvariant()
            $age = [BitConverter]::ToUInt32($eb, [int]$rawPtr + 20)
            $np = [int]$rawPtr + 24
            $ne = $np
            while ($ne -lt ($rawPtr + $rawSz) -and $ne -lt $eb.Length -and $eb[$ne] -ne 0) { $ne++ }
            $pdbName = [Text.Encoding]::ASCII.GetString($eb, $np, $ne - $np)
        }
        break
    }
}

$pb = [IO.File]::ReadAllBytes($pdbFull)
$expectedMagic = [byte[]](
    0x4D,0x69,0x63,0x72,0x6F,0x73,0x6F,0x66,0x74,0x20,0x43,0x2F,0x43,0x2B,0x2B,0x20,
    0x4D,0x53,0x46,0x20,0x37,0x2E,0x30,0x30,0x0D,0x0A,0x1A,0x44,0x53,0x00,0x00,0x00
)
$msfValid = ($pb.Length -ge 56)
if ($msfValid) {
    for ($mi = 0; $mi -lt 32; $mi++) {
        if ($pb[$mi] -ne $expectedMagic[$mi]) { $msfValid = $false; break }
    }
}
$blockSize = if ($pb.Length -ge 36) { [BitConverter]::ToUInt32($pb, 32) } else { 0 }
$blockCount = if ($pb.Length -ge 44) { [BitConverter]::ToUInt32($pb, 40) } else { 0 }
if ($blockSize -eq 0 -or $pb.Length -lt $blockSize) { $msfValid = $false }

$streamCount = 0
$sourceFile = ''
$functions = @()
$lines = @()

function Read-AsciiZ([byte[]]$Buf, [int]$Off, [int]$Limit) {
    $e = $Off
    while ($e -lt $Limit -and $e -lt $Buf.Length -and $Buf[$e] -ne 0) { $e++ }
    if ($e -le $Off) { return '' }
    return [Text.Encoding]::ASCII.GetString($Buf, $Off, $e - $Off)
}

function Read-MsfStream([byte[]]$PdbBytes, [uint32]$Bs, [uint32[]]$Blocks, [uint32]$Size) {
    $out = New-Object byte[] $Size
    $dst = 0
    foreach ($blk in $Blocks) {
        if ($dst -ge $Size) { break }
        $srcOff = [int]($blk * $Bs)
        $chunk = [Math]::Min([int]$Bs, [int]$Size - $dst)
        if ($srcOff -lt 0 -or ($srcOff + $chunk) -gt $PdbBytes.Length) { break }
        [Array]::Copy($PdbBytes, $srcOff, $out, $dst, $chunk)
        $dst += $chunk
    }
    return $out
}

if ($msfValid -and $pb.Length -ge 56) {
    try {
        $dirBytes = [BitConverter]::ToUInt32($pb, 44)
        $dirMapBlk = [BitConverter]::ToUInt32($pb, 52)
        $dirBlockCount = [int][Math]::Ceiling($dirBytes / [double]$blockSize)
        $dirBlocks = New-Object uint32[] $dirBlockCount
        for ($di = 0; $di -lt $dirBlockCount; $di++) {
            $dirBlocks[$di] = [BitConverter]::ToUInt32($pb, [int]($dirMapBlk * $blockSize) + $di * 4)
        }
        $dirBuf = Read-MsfStream $pb $blockSize $dirBlocks $dirBytes
        $streamCount = [int][BitConverter]::ToUInt32($dirBuf, 0)
        $streamSizes = New-Object uint32[] $streamCount
        for ($si = 0; $si -lt $streamCount; $si++) {
            $streamSizes[$si] = [BitConverter]::ToUInt32($dirBuf, 4 + $si * 4)
        }
        $pos = 4 + $streamCount * 4
        $streamBlocksList = New-Object System.Collections.Generic.List[object]
        for ($si = 0; $si -lt $streamCount; $si++) {
            $sz = $streamSizes[$si]
            $nb = if ($sz -eq 0 -or $sz -eq [uint32]::MaxValue) { 0 } else { [int][Math]::Ceiling($sz / [double]$blockSize) }
            $blks = New-Object uint32[] $nb
            for ($bi = 0; $bi -lt $nb; $bi++) {
                $blks[$bi] = [BitConverter]::ToUInt32($dirBuf, $pos)
                $pos += 4
            }
            $streamBlocksList.Add($blks)
        }

        # Decode module symbol/C13 stream(s) starting with CV_SIGNATURE_C13 == 4
        for ($si = 1; $si -lt $streamCount; $si++) {
            $sz = $streamSizes[$si]
            if ($sz -lt 8 -or $sz -eq [uint32]::MaxValue) { continue }
            $sbuf = Read-MsfStream $pb $blockSize $streamBlocksList[$si] $sz
            $sig = [BitConverter]::ToUInt32($sbuf, 0)
            if ($sig -ne 4) { continue }

            # Scan CV symbol records (uint16 recLen, uint16 recKind)
            $p = 4
            $foundC13 = $false
            while (($p + 4) -le $sbuf.Length) {
                $recLen = [int][BitConverter]::ToUInt16($sbuf, $p)
                $recKind = [int][BitConverter]::ToUInt16($sbuf, $p + 2)
                # Detect C13 subsection boundary (0xF2, 0xF3, 0xF4 as uint32)
                $u32Kind = [BitConverter]::ToUInt32($sbuf, $p)
                if ($u32Kind -eq 0xF2 -or $u32Kind -eq 0xF3 -or $u32Kind -eq 0xF4) {
                    $foundC13 = $true
                    break
                }
                if ($recLen -lt 2 -or ($p + 2 + $recLen) -gt $sbuf.Length) {
                    # Also try scanning forward for 0xF3 / 0xF2 subsection marker
                    break
                }
                if ($recKind -eq 0x1110 -and $recLen -ge 40) {
                    $fnLen = [BitConverter]::ToUInt32($sbuf, $p + 16)
                    $fnOff = [BitConverter]::ToUInt32($sbuf, $p + 32)
                    $fnName = Read-AsciiZ $sbuf ($p + 39) ($p + 2 + $recLen)
                    if (-not $fnName) {
                        $fnName = Read-AsciiZ $sbuf ($p + 40) ($p + 2 + $recLen)
                    }
                    $functions += [ordered]@{
                        name = $fnName
                        offset = $fnOff
                        length = $fnLen
                    }
                }
                $p += 2 + $recLen
            }

            # Locate C13 subsections cleanly (scan from $p if needed)
            $subPos = $p
            if (-not $foundC13) {
                for ($sp = 4; ($sp + 8) -le $sbuf.Length; $sp += 4) {
                    $k = [BitConverter]::ToUInt32($sbuf, $sp)
                    $l = [BitConverter]::ToUInt32($sbuf, $sp + 4)
                    if (($k -eq 0xF3 -or $k -eq 0xF2) -and $l -gt 0 -and ($sp + 8 + $l) -le $sbuf.Length) {
                        $subPos = $sp
                        $foundC13 = $true
                        break
                    }
                }
            }

            while ($foundC13 -and ($subPos + 8) -le $sbuf.Length) {
                $subKind = [BitConverter]::ToUInt32($sbuf, $subPos)
                $subLen = [int][BitConverter]::ToUInt32($sbuf, $subPos + 4)
                $dataStart = $subPos + 8
                $dataEnd = $dataStart + $subLen
                if ($subLen -le 0 -or $dataEnd -gt $sbuf.Length) { break }

                if ($subKind -eq 0xF3 -and -not $sourceFile) {
                    $sfOff = if ($sbuf[$dataStart] -eq 0) { $dataStart + 1 } else { $dataStart }
                    $sourceFile = Read-AsciiZ $sbuf $sfOff $dataEnd
                } elseif ($subKind -eq 0xF2 -and $subLen -ge 24) {
                    $offCon = [BitConverter]::ToUInt32($sbuf, $dataStart)
                    $fileBlockOff = $dataStart + 12
                    if (($fileBlockOff + 12) -le $dataEnd) {
                        $nLines = [int][BitConverter]::ToUInt32($sbuf, $fileBlockOff + 4)
                        $lineRecOff = $fileBlockOff + 12
                        for ($li = 0; $li -lt $nLines; $li++) {
                            $lo = $lineRecOff + $li * 8
                            if (($lo + 8) -gt $dataEnd) { break }
                            $lOff = [BitConverter]::ToUInt32($sbuf, $lo) + $offCon
                            $lRaw = [BitConverter]::ToUInt32($sbuf, $lo + 4)
                            $lNum = $lRaw -band 0x00FFFFFF
                            $lines += [ordered]@{
                                offset = $lOff
                                line = $lNum
                            }
                        }
                    }
                }

                $padded = ($subLen + 3) -band (-bnot 3)
                $subPos = $dataStart + $padded
            }

            if ($functions.Count -gt 0 -or $lines.Count -gt 0 -or $sourceFile) { break }
        }
    } catch {
        # Keep backward-compatible MSF validity report even if custom stream layout differs
    }
}

[ordered]@{
    ok = [bool]($cvSig -eq 'RSDS' -and $msfValid)
    exe = $exeFull
    pdb = $pdbFull
    debug_rva = $dbgRva
    codeview_sig = $cvSig
    guid = $guidStr
    age = $age
    embedded_pdb_name = $pdbName
    msf_valid = $msfValid
    block_size = $blockSize
    block_count = $blockCount
    pdb_bytes = $pb.Length
    stream_count = $streamCount
    source_file = $sourceFile
    symbol_count = $functions.Count
    line_count = $lines.Count
    functions = @($functions)
    lines = @($lines)
} | ConvertTo-Json -Depth 6 -Compress
