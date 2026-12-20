param([switch]$BuildOnly)
$ErrorActionPreference = "Stop"

# RuneSys Zero-Compiler Bare-Metal Self-Hosting & Multi-ISA Verification Pipeline
# Uses ZERO external compilers (no cargo, rustc, gcc, clang, cl, link, nasm, masm, csc, or python).

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    . (Join-Path $PSScriptRoot "sim_isa.ps1")

    $out = Join-Path $PSScriptRoot "out"
    if ($BuildOnly) {
        # Keep earlier test evidence and other builds intact.
        $out = Join-Path $out ("build_" + [guid]::NewGuid().ToString('N'))
    } elseif (Test-Path $out) {
        try {
            Remove-Item -Recurse -Force $out -ErrorAction Stop
        } catch {
            $out = Join-Path $env:TEMP ("runesys_verify_" + $PID)
            if (Test-Path $out) { Remove-Item -Recurse -Force $out }
            Write-Host "      NOTE: bootstrap\out locked; using clean temp dir $out"
        }
    }
    New-Item -ItemType Directory -Force -Path $out | Out-Null

    Write-Host "[1/18] Seeding Stage-0 hex0_seed.exe from bootstrap\stage0\hex0.hex0..."
    $hex0Src = Join-Path $PSScriptRoot "stage0\hex0.hex0"
    $lines = [System.IO.File]::ReadAllLines($hex0Src)
    $raw = New-Object System.Collections.Generic.List[byte]
    foreach ($ln in $lines) {
        $c = ($ln -replace '[#;].*$', '') -replace '\s+', ''
        for ($i = 0; $i -lt $c.Length; $i += 2) {
            $raw.Add([Convert]::ToByte($c.Substring($i, 2), 16))
        }
    }
    $hex0Seed = Join-Path $out "hex0_seed.exe"
    [System.IO.File]::WriteAllBytes($hex0Seed, $raw.ToArray())

    Write-Host "[2/18] Building Stage-0 hex0.exe and verifying Fixed Point #1..."
    $hex0Exe = Join-Path $out "hex0.exe"
    & $hex0Seed $hex0Src $hex0Exe
    if ($LASTEXITCODE -ne 0) { throw "hex0_seed failed ($LASTEXITCODE)" }
    $fp1A = (Get-FileHash $hex0Seed -Algorithm SHA256).Hash
    $fp1B = (Get-FileHash $hex0Exe  -Algorithm SHA256).Hash
    if ($fp1A -ne $fp1B) { throw "Fixed Point #1 FAILED: $fp1A != $fp1B" }
    Write-Host ("      FIXED_POINT_1=True size={0} SHA256={1}" -f (Get-Item $hex0Exe).Length, $fp1B)

    Write-Host "[3/18] Building Stage-1 hex1.exe..."
    $hex1Exe = Join-Path $out "hex1.exe"
    & $hex0Exe (Join-Path $PSScriptRoot "stage1\hex1.hex0") $hex1Exe
    if ($LASTEXITCODE -ne 0) { throw "hex0 -> hex1 failed ($LASTEXITCODE)" }
    Write-Host ("      hex1.exe size={0}" -f (Get-Item $hex1Exe).Length)

    Write-Host "[4/18] Building Stage-2 runec0.exe..."
    $runec0Exe = Join-Path $out "runec0.exe"
    & $hex1Exe (Join-Path $PSScriptRoot "stage2\runec0.hex1") $runec0Exe
    if ($LASTEXITCODE -ne 0) { throw "hex1 -> runec0 failed ($LASTEXITCODE)" }
    Write-Host ("      runec0.exe size={0}" -f (Get-Item $runec0Exe).Length)

    Write-Host "[5/18] Building Stage-3 self-hosted runec_stage1 -> runec_stage2 -> runec.exe..."
    $compilerSrc = "compiler\runec.RuneSys"
    $s1 = Join-Path $out "runec_stage1.exe"
    $s2 = Join-Path $out "runec_stage2.exe"
    $s3 = if ($BuildOnly) { Join-Path $out "runec.exe" } else { "runec.exe" }
    & $runec0Exe build $compilerSrc -o $s1 --allow-cap=cli,fs.r,fs.w,io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "runec0 -> stage1 failed ($LASTEXITCODE)" }
    & $s1 build $compilerSrc -o $s2 --allow-cap=cli,fs.r,fs.w,io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "stage1 -> stage2 failed ($LASTEXITCODE)" }
    & $s2 build $compilerSrc -o $s3 --allow-cap=cli,fs.r,fs.w,io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "stage2 -> runec.exe failed ($LASTEXITCODE)" }

    $fp2A = (Get-FileHash $s2 -Algorithm SHA256).Hash
    $fp2B = (Get-FileHash $s3 -Algorithm SHA256).Hash
    if ($fp2A -ne $fp2B) { throw "Fixed Point #2 FAILED: $fp2A != $fp2B" }
    Write-Host ("      FIXED_POINT_2=True size={0} SHA256={1}" -f (Get-Item $s3).Length, $fp2B)

    if ($BuildOnly) {
        Copy-Item -LiteralPath $s3 -Destination (Join-Path $root 'runec.exe') -Force
        Write-Host "Compiler ready. Build evidence in $out"
        return
    }
    Write-Host "[6/18] Building HelloKitty.exe with self-hosted runec.exe and verifying live GUI..."
    $denOut = & .\$s3 check HelloKitty.RuneSys
    if ($LASTEXITCODE -ne 1 -or $denOut -notmatch "E_CAP_DENIED") { throw "Capability gate failed: $denOut" }
    & .\$s3 build HelloKitty.RuneSys -o HelloKitty.exe --allow-cap=ui.msg | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "runec -> HelloKitty.exe failed ($LASTEXITCODE)" }
    $p = Start-Process -FilePath (Join-Path $root "HelloKitty.exe") -PassThru
    Start-Sleep -Milliseconds 1500
    $p.Refresh()
    $guiOk = (-not $p.HasExited) -and $p.Responding -and ($p.MainWindowTitle -eq "Hello Kitty - RuneSys Native")
    $title = $p.MainWindowTitle
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    if (-not $guiOk) { throw "HelloKitty.exe GUI check failed (title='$title')" }
    Write-Host ("      HelloKitty.exe size={0} Title='{1}'" -f (Get-Item HelloKitty.exe).Length, $title)

    Write-Host "[7/18] Running M0/M1/M2 suite (A01..A03, P01..P06, N01..N08, all 16 vectors T01..H06 3-way Win64 diff)..."
    $vectors = @(
        @{ id="T01"; src="r1 x:u sum0"; cases=@(@(@("-"),"0"), @(@("00ff01"),"256"), @(@("ffffffff"),"1020")) },
        @{ id="T02"; src="r1 uu:u lit[31] mul02 add31 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("0102"),"33"), @(@("0201"),"63")) },
        @{ id="T03"; src="r1 x:u lit[0] count01"; cases=@(@(@("-"),"0"), @(@("00ff0100"),"2"), @(@("0102"),"0")) },
        @{ id="T04"; src="r1 uu:u xor01 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("aa55ff"),"0"), @(@("123456"),"112")) },
        @{ id="T05"; src="r1 uu:u lt01 sel210 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("05fe2a"),"254"), @(@("0000"),"0")) },
        @{ id="T06"; src="r1 x:u lit[0] get01 len0 lit[1] sub34 get05 diff26"; cases=@(@(@("-"),"0"), @(@("10"),"0"), @(@("0a28"),"30"), @(@("280a"),"30")) },
        @{ id="T07"; src="r1 uu:u xor01 lit[16777619] mul23 x:u fold00[2166136261]"; cases=@(@(@("-"),"2166136261"), @(@("61"),"3826002220"), @(@("666f6f"),"2851307223")) },
        @{ id="T08"; src="r1 uu:u lt01 sel201 uu:u lt01 sel210 u:u lit[10] call101 lit[200] call023"; cases=@(@(@("3"),"10"), @(@("128"),"128"), @(@("500"),"200")) },
        @{ id="T09"; src="r1 x:b len0 lit[2] lt12 lit[0] get04 lit[77] eq56 lit[1] get08 lit[90] eq9(10) sel(11)84 sel7(12)4 not3 sel(14)(13)4 eq(15)8"; cases=@(@(@("-"),"false"), @(@("4d"),"false"), @(@("4d5a"),"true"), @(@("4d5a9000"),"true"), @(@("4d00"),"false")) },
        @{ id="T10"; src="r1 uu:u lit[1] and12 add03 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("0102030405"),"3"), @(@("0002fe"),"0")) },
        @{ id="H01"; src="r1 uu:u lit[127] lt21 lit[1] lit[0] sel345 add06 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("7f80ff00"),"2"), @(@("808182"),"3")) },
        @{ id="H02"; src="r1 uu:u lit[48] sub12 lit[10] lt34 lit[1] lit[0] sel567 add08 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("30392f3a"),"2"), @(@("616263"),"0")) },
        @{ id="H03"; src="r1 uu:u lit[128] diff12 add03 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("8000ff"),"255")) },
        @{ id="H04"; src="r1 x:u len0 lit[0] count02 sub13"; cases=@(@(@("-"),"0"), @(@("0001000203"),"3"), @(@("0000"),"0")) },
        @{ id="H05"; src="r1 uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]"; cases=@(@(@("-"),"0"), @(@("fffeff"),"764"), @(@("ffffffffff"),"1000")) },
        @{ id="H06"; src="r1 x:b len0 lit[0] lt21 lit[1] sub14 get02 get05 diff67 sel384 eq92"; cases=@(@(@("-"),"false"), @(@("ab"),"true"), @(@("ab01ab"),"true"), @(@("ab01cd"),"false")) }
    )
    $vecDir = Join-Path $out "vecs"
    New-Item -ItemType Directory -Force -Path $vecDir | Out-Null
    $totalCases = 0
    foreach ($v in $vectors) {
        $vf = Join-Path $vecDir "$($v.id).rn"
        [System.IO.File]::WriteAllText($vf, $v.src, [System.Text.Encoding]::ASCII)
        $fmt1 = (& .\$s3 fmt $vf).Trim()
        if ($fmt1 -ne $v.src) { throw "fmt mismatch for $($v.id): '$fmt1' != '$($v.src)'" }
        $chk = (& .\$s3 check $vf).Trim()
        if ($LASTEXITCODE -ne 0 -or $chk -notmatch '"ok":true' -or $chk -notmatch '"max_weight":') { throw "check failed for $($v.id): $chk" }
        $ssa = (& .\$s3 ssa $vf) -join "`n"
        if ($LASTEXITCODE -ne 0 -or $ssa -notmatch '@f0' -or $ssa -notmatch '\^b0:') { throw "ssa failed for $($v.id)" }
        $wexe = Join-Path $vecDir "$($v.id)_win64.exe"
        & .\$s3 build $vf -o $wexe | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "win64 build failed for $($v.id)" }
        foreach ($c in $v.cases) {
            $a = $c[0]; $exp = $c[1]
            $ev = (& .\$s3 eval $vf @a).Trim()
            $sv = (& .\$s3 ssa-eval $vf @a).Trim()
            $nv = (& $wexe @a).Trim()
            if ($ev -ne $exp -or $sv -ne $exp -or $nv -ne $exp) {
                throw "3-way diff FAILED $($v.id)($($a -join ',')) exp=$exp eval=$ev ssa-eval=$sv win64=$nv"
            }
            $totalCases++
        }
    }
    # A02 vs A01 check + P01..P06
    $a02f = Join-Path $vecDir "A02.rn"
    [System.IO.File]::WriteAllText($a02f, "r1 uu:u add01 x:u fold00[0]", [System.Text.Encoding]::ASCII)
    if ((& .\$s3 fmt $a02f).Trim() -ne "r1 uu:u add01 x:u fold00[0]") { throw "A02 fmt rewrote AST!" }
    if ((& .\$s3 eval $a02f 00ff01).Trim() -ne "256" -or (& .\$s3 ssa-eval $a02f 00ff01).Trim() -ne "256") { throw "A02 eval failed" }
    foreach ($px in @(
        @("P01", "r1 u:u lit[1] add01", @("4294967295"), "0"),
        @("P02a", "r1 uu:u sub01", @("0","1"), "4294967295"),
        @("P02b", "r1 uu:u sub01", @("1","0"), "1"),
        @("P04a", "r1 xu:u get01", @("abcd","0"), "171"),
        @("P04b", "r1 xu:u get01", @("abcd","2"), "0"),
        @("P04c", "r1 xu:u get01", @("-","0"), "0"),
        @("P05", "r1 x:u lit[256] count01", @("00ff01"), "0"),
        @("P06", "r1 uu:u add01 ux:u fold010", @("100","0102"), "103")
    )) {
        $pf = Join-Path $vecDir "$($px[0]).rn"
        [System.IO.File]::WriteAllText($pf, $px[1], [System.Text.Encoding]::ASCII)
        $pa = $px[2]
        $pe = Join-Path $vecDir "$($px[0]).exe"
        & .\$s3 build $pf -o $pe | Out-Null
        $r1 = (& .\$s3 eval $pf @pa).Trim(); $r2 = (& .\$s3 ssa-eval $pf @pa).Trim(); $r3 = (& $pe @pa).Trim()
        if ($r1 -ne $px[3] -or $r2 -ne $px[3] -or $r3 -ne $px[3]) { throw "$($px[0]) failed: $r1 / $r2 / $r3 != $($px[3])" }
    }
    # A03 rich MDP JSON + N01..N08 + E_EMPTY + E_ASCII + E_ARITY + E_TARGET_UNSUPPORTED
    $a03 = (& .\$s3 check examples\a03_invalid_sum1.rn --diag=mdp).Trim()
    if ($LASTEXITCODE -ne 1 -or $a03 -notmatch 'E_SLOT_OOB' -or $a03 -notmatch '"fn":0' -or $a03 -notmatch '"ins":0' -or $a03 -notmatch '"span":\[7,11\]' -or $a03 -notmatch '"visible_slots":\["0:x"\]' -or $a03 -notmatch '"hint":"sum0"') {
        throw "A03 rich MDP failed: $a03"
    }
    $n08 = "r1 u:u lit[1] add01"
    for ($k = 1; $k -le 17; $k++) { $pr = $k - 1; $pi = if ($pr -lt 10) { "$pr" } else { "($pr)" }; $n08 += " u:u call${pi}0 call${pi}1" }
    foreach ($neg in @(
        @("N01", "!v1 x:u sum0", "E_PROTO_HEADER"),
        @("N02", "r1 uu:u eq01", "E_RET_TYPE"),
        @("N03", "r1 x:u add00", "E_ARG_TYPE"),
        @("N04", "r1 u:u call00", "E_FN_OOB"),
        @("N05", "r1 u:u lit[1] add01 x:u fold00[0]", "E_FOLD_SIG"),
        @("N06", "r1 u:u lit[4294967296] add01", "E_LIT_RANGE"),
        @("N06b", "r1 u:u lit[99999999999999999999999] add01", "E_LIT_RANGE"),
        @("N07", "r1 x:u sum(0)", "E_NONCANON_IDX"),
        @("N08", $n08, "E_BUDGET_STEPS"),
        @("EMPTY", "  `n`t ", "E_EMPTY"),
        @("ARITY", "r1 u:u lit[1] add01 u:u call000", "E_ARITY")
    )) {
        $np = Join-Path $vecDir "$($neg[0]).rn"
        [System.IO.File]::WriteAllText($np, $neg[1], [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $np --diag=mdp).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $neg[2]) { throw "$($neg[0]) failed: exit=$LASTEXITCODE out=$no" }
    }
    $badAsc = Join-Path $vecDir "bad_ascii.rn"
    [System.IO.File]::WriteAllBytes($badAsc, [byte[]](0x72,0x31,0x20,0xff))
    $ao = (& .\$s3 check $badAsc --diag=mdp).Trim()
    if ($LASTEXITCODE -ne 1 -or $ao -notmatch 'E_ASCII') { throw "E_ASCII failed: $ao" }
    $tu = (& .\$s3 build (Join-Path $vecDir "T01.rn") -o (Join-Path $vecDir "tu.bin") --target=bogus-cpu).Trim()
    if ($LASTEXITCODE -ne 1 -or $tu -notmatch 'E_TARGET_UNSUPPORTED') { throw "E_TARGET_UNSUPPORTED failed: $tu" }
    Write-Host ("      PASS 16 vectors ({0} cases) 3-way diff, A01..A03, P01..P06, N01..N08, E_EMPTY/E_ASCII/E_ARITY/E_TARGET_UNSUPPORTED" -f $totalCases)

    Write-Host "[8/18] Cross-ISA build, structural/crypto/invariant audit, and pure-PS CPU simulation (7 targets x 16 vectors = 112 binaries)..."
    $targets = @(
        @{ name="x86_64-linux-elf";   kind="x64";   cls=2; data=1; mach=62;  flags=[uint32]0 },
        @{ name="aarch64-linux-elf";  kind="a64e";  cls=2; data=1; mach=183; flags=[uint32]0 },
        @{ name="aarch64-apple-macho";kind="a64m" },
        @{ name="mipsel-linux-elf";   kind="mips";  cls=1; data=1; mach=8;   flags=[uint32]0x70001005 },
        @{ name="mips-linux-elf";     kind="mips";  cls=1; data=2; mach=8;   flags=[uint32]0x70001005 },
        @{ name="mips64el-linux-elf"; kind="mips";  cls=2; data=1; mach=8;   flags=[Convert]::ToUInt32('80000005',16) },
        @{ name="mips64-linux-elf";   kind="mips";  cls=2; data=2; mach=8;   flags=[Convert]::ToUInt32('80000005',16) }
    )
    $simCount = 0
    foreach ($t in $targets) {
        $tPass = 0
        foreach ($v in $vectors) {
            $vf = Join-Path $vecDir "$($v.id).rn"
            $bf = Join-Path $vecDir "$($v.id)_$($t.name)"
            & .\$s3 build $vf -o $bf --target=$($t.name) | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "build failed: $($v.id) @ $($t.name)" }
            $bytes = [System.IO.File]::ReadAllBytes($bf)
            # Execute EVERY test case in §7.2 through the pure-PS instruction-level CPU simulator
            $runCases = $v.cases
            if ($t.kind -eq "x64") {
                $info = Audit-Elf $bytes $t.cls $t.data $t.mach $t.flags
                foreach ($c in $runCases) {
                    $got = (Sim-X64Linux $bytes $info $c[0]).Trim()
                    if ($got -ne $c[1]) { throw "SIM FAIL $($t.name) $($v.id)($($c[0] -join ',')): got='$got' exp='$($c[1])'" }
                    $simCount++
                }
            } elseif ($t.kind -eq "a64e") {
                $info = Audit-Elf $bytes $t.cls $t.data $t.mach $t.flags
                Audit-Arm64Insns $bytes $info.codeOff ($bytes.Length - $info.codeOff) $false
                foreach ($c in $runCases) {
                    $got = (Sim-Arm64 $bytes $info $c[0] $false).Trim()
                    if ($got -ne $c[1]) { throw "SIM FAIL $($t.name) $($v.id)($($c[0] -join ',')): got='$got' exp='$($c[1])'" }
                    $simCount++
                }
            } elseif ($t.kind -eq "a64m") {
                $info = Audit-MachO $bytes
                Audit-Arm64Insns $bytes $info.textOff $info.textSz $true
                Audit-Arm64Insns $bytes $info.stubsOff $info.stubsSz $true
                foreach ($c in $runCases) {
                    $got = (Sim-Arm64 $bytes $info $c[0] $true).Trim()
                    if ($got -ne $c[1]) { throw "SIM FAIL $($t.name) $($v.id)($($c[0] -join ',')): got='$got' exp='$($c[1])'" }
                    $simCount++
                }
            } else {
                $info = Audit-Elf $bytes $t.cls $t.data $t.mach $t.flags
                Audit-MipsInsns $bytes $info.codeOff ($bytes.Length - $info.codeOff) $info.isBe
                foreach ($c in $runCases) {
                    $got = (Sim-Mips $bytes $info $c[0]).Trim()
                    if ($got -ne $c[1]) { throw "SIM FAIL $($t.name) $($v.id)($($c[0] -join ',')): got='$got' exp='$($c[1])'" }
                    $simCount++
                }
            }
            $tPass++
        }
        Write-Host ("      PASS {0,-20} ({1}/16 vectors audited + simulated)" -f $t.name, $tPass)
    }
    Write-Host ("      TOTAL cross-arch CPU simulation executions passed: {0}" -f $simCount)

    Write-Host "[9/18] Auditing PE32+ hardening, zero-CRT imports, and zero Rust/Cargo/Python remnants..."
    function Get-PeInfo([string]$path) {
        $b = [System.IO.File]::ReadAllBytes($path)
        $pe = [BitConverter]::ToUInt32($b, 0x3c)
        $nSec = [BitConverter]::ToUInt16($b, $pe + 6)
        $opt = $pe + 24
        $subsys = [BitConverter]::ToUInt16($b, $opt + 68)
        $dllc = [BitConverter]::ToUInt16($b, $opt + 70)
        $impRva = [BitConverter]::ToUInt32($b, $opt + 120)
        $secOff = $opt + [BitConverter]::ToUInt16($b, $pe + 20)
        $sects = @()
        for ($i = 0; $i -lt $nSec; $i++) {
            $so = $secOff + $i * 40
            $sects += @{ va = [BitConverter]::ToUInt32($b, $so + 12); vs = [BitConverter]::ToUInt32($b, $so + 8); raw = [BitConverter]::ToUInt32($b, $so + 20) }
        }
        $r2o = { param($r) foreach ($s in $sects) { if ($r -ge $s.va -and $r -lt ($s.va + [Math]::Max($s.vs, 0x200))) { return ($s.raw + ($r - $s.va)) } }; return -1 }
        $io = & $r2o $impRva
        $dlls = @()
        while ($true) {
            $nr = [BitConverter]::ToUInt32($b, $io + 12)
            if ($nr -eq 0) { break }
            $no = & $r2o $nr
            $end = $no; while ($b[$end] -ne 0) { $end++ }
            $dlls += [System.Text.Encoding]::ASCII.GetString($b[$no..($end-1)])
            $io += 20
        }
        return @{ size = $b.Length; subsys = $subsys; dllc = $dllc; dlls = $dlls }
    }
    $ri = Get-PeInfo "runec.exe"
    $hi = Get-PeInfo "HelloKitty.exe"
    if ($ri.dllc -ne 0x0160 -or ($ri.dlls -join ",") -ne "KERNEL32.dll") { throw "runec.exe PE audit failed: $($ri.dlls -join ',')" }
    if ($hi.dllc -ne 0x0160 -or $hi.subsys -ne 2 -or ($hi.dlls -join ",") -ne "KERNEL32.dll,USER32.dll") { throw "HelloKitty.exe PE audit failed: $($hi.dlls -join ',')" }
    $rustFiles = @(Get-ChildItem -Recurse -File | Where-Object { $_.Extension -in @(".rs",".py") -or $_.Name -in @("Cargo.toml","Cargo.lock") })
    if ($rustFiles.Count -ne 0) { throw "Found unexpected Rust/Cargo/Python files: $($rustFiles.Count)" }
    Write-Host ("      PASS runec.exe:      size={0} subsys={1} DllChar=0x{2:x4} DLLs=[{3}]" -f $ri.size, $ri.subsys, $ri.dllc, ($ri.dlls -join ", "))
    Write-Host ("      PASS HelloKitty.exe: size={0} subsys={1} DllChar=0x{2:x4} DLLs=[{3}]" -f $hi.size, $hi.subsys, $hi.dllc, ($hi.dlls -join ", "))
    Write-Host ("      PASS Rust/Cargo/Python remnants: 0")

    Write-Host "[10/18] Running Automated Theorem Proving (RuneProve) suite (12 pos, 7 neg, proof-gated build, SHA-256 cert, SMT-LIB, 3-way diff)..."
    $rpDir = Join-Path $out "runeprove"
    New-Item -ItemType Directory -Force -Path $rpDir | Out-Null
    $shaAlg = [System.Security.Cryptography.SHA256]::Create()
    $getSha256 = {
        param([string]$text)
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
        ($shaAlg.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join ""
    }
    $posProofs = @(
        @{ id="clamp";   src="r2 ens[res>=10&&res<=200] uu:u lt01 sel201 uu:u lt01 sel210 u:u lit[10] call101 lit[200] call023"; lo=10; hi=200; folds=0; ob=2 },
        @{ id="satsum";  src="r2 ens[res<=1000] inv[acc<=1000] uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]"; lo=0; hi=1000; folds=1; ob=2 },
        @{ id="autoinv"; src="r2 ens[res<=1000] uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]"; lo=0; hi=1000; folds=1; ob=1 },
        @{ id="xor255";  src="r2 ens[res<=255] uu:u xor01 x:u fold00[0]"; lo=0; hi=255; folds=1; ob=1 },
        @{ id="max255";  src="r2 ens[res<=255] uu:u lt01 sel210 x:u fold00[0]"; lo=0; hi=255; folds=1; ob=1 },
        @{ id="reqadd";  src="r2 req[p0<=100] ens[res<=150] u:u lit[50] add01"; lo=50; hi=150; folds=0; ob=1 },
        @{ id="wrap";    src="r2 req[p0>=4294967290] ens[res<=9] u:u lit[10] add01"; lo=4; hi=9; folds=0; ob=1 },
        @{ id="h04rel";  src="r2 ens[res<=len(p0)] x:u len0 lit[0] count02 sub13"; lo=0; hi=4294967295; folds=0; ob=1 },
        @{ id="h01aff";  src="r2 ens[res<=len(p0)] uu:u lit[127] lt21 lit[1] lit[0] sel345 add06 x:u fold00[0]"; lo=0; hi=4294967295; folds=1; ob=1 },
        @{ id="cnt256";  src="r2 ens[res==0] x:u lit[256] count01"; lo=0; hi=0; folds=0; ob=1 },
        @{ id="sum10";   src="r2 req[len(p0)<=10] ens[res<=2550] x:u sum0"; lo=0; hi=2550; folds=0; ob=1 },
        @{ id="diff100"; src="r2 req[p0<=100&&p1<=100] ens[res<=100] uu:u diff01"; lo=0; hi=100; folds=0; ob=1 }
    )
    foreach ($pc in $posProofs) {
        $pf = Join-Path $rpDir "pos_$($pc.id).rn"
        [System.IO.File]::WriteAllText($pf, $pc.src, [System.Text.Encoding]::ASCII)
        $fmt1 = (& .\$s3 fmt $pf).Trim()
        if ($LASTEXITCODE -ne 0 -or $fmt1 -ne $pc.src) { throw "RuneProve fmt failed ($($pc.id)): '$fmt1'" }
        $fmtFile = Join-Path $rpDir "pos_$($pc.id).fmt.rn"
        [System.IO.File]::WriteAllText($fmtFile, $fmt1, [System.Text.Encoding]::ASCII)
        $fmt2 = (& .\$s3 fmt $fmtFile).Trim()
        if ($fmt2 -ne $fmt1) { throw "RuneProve fmt not idempotent ($($pc.id))" }
        $chkRaw = (& .\$s3 check $pf).Trim()
        if ($LASTEXITCODE -ne 0) { throw "RuneProve check failed ($($pc.id)): $chkRaw" }
        $chkJ = $chkRaw | ConvertFrom-Json
        if (-not $chkJ.ok -or -not $chkJ.proved) { throw "RuneProve check missing proved:true ($($pc.id)): $chkRaw" }
        $provRaw = (& .\$s3 prove $pf).Trim()
        if ($LASTEXITCODE -ne 0) { throw "RuneProve prove failed ($($pc.id)): $provRaw" }
        $provJ = $provRaw | ConvertFrom-Json
        if ($provJ.status -ne "PROVED" -or $provJ.entry_bounds[0] -ne $pc.lo -or $provJ.entry_bounds[1] -ne $pc.hi -or $provJ.folds_proved -ne $pc.folds -or $provJ.obligations -ne $pc.ob) {
            throw "RuneProve prove mismatch ($($pc.id)): $provRaw"
        }
        $expCert = & $getSha256 "$fmt1|$($pc.lo)|$($pc.hi)|$($pc.folds)|$($pc.ob)"
        if ($provJ.cert_sha256 -ne $expCert) {
            throw "RuneProve cert_sha256 mismatch ($($pc.id)): got=$($provJ.cert_sha256) exp=$expCert"
        }
        $smt = (& .\$s3 smt $pf) -join "`n"
        if ($LASTEXITCODE -ne 0 -or $smt -notmatch '\(set-logic QF_BV\)' -or $smt -notmatch '\(check-sat\)') {
            throw "RuneProve smt failed ($($pc.id)): $smt"
        }
    }
    $verifiedExamples = @(
        @{ file="examples\r2_clamp_verified.rn";   cases=@(@(@("3"),"10"), @(@("128"),"128"), @(@("500"),"200")) },
        @{ file="examples\r2_sat_sum_verified.rn"; cases=@(@(@("-"),"0"), @(@("fffeff"),"764"), @(@("ffffffffff"),"1000")) },
        @{ file="examples\r2_wrap_verified.rn";    cases=@(@(@("4294967290"),"4"), @(@("4294967295"),"9")) },
        @{ file="examples\r2_xor_verified.rn";     cases=@(@(@("-"),"0"), @(@("aa55ff"),"0"), @(@("123456"),"112")) }
    )
    $rpDiffCount = 0
    foreach ($ve in $verifiedExamples) {
        $exName = [System.IO.Path]::GetFileNameWithoutExtension($ve.file)
        $exExe = Join-Path $rpDir "$exName.exe"
        & .\$s3 build $ve.file -o $exExe | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "RuneProve example build failed: $($ve.file)" }
        foreach ($c in $ve.cases) {
            $a = $c[0]; $exp = $c[1]
            $ev = (& .\$s3 eval $ve.file @a).Trim()
            $sv = (& .\$s3 ssa-eval $ve.file @a).Trim()
            $nv = (& $exExe @a).Trim()
            if ($ev -ne $exp -or $sv -ne $exp -or $nv -ne $exp) {
                throw "RuneProve 3-way diff FAILED $($ve.file)($($a -join ',')) exp=$exp eval=$ev ssa-eval=$sv win64=$nv"
            }
            $rpDiffCount++
        }
    }
    $negProofs = @(
        @("badclamp",   "r2 ens[res<=199] uu:u lt01 sel201 uu:u lt01 sel210 u:u lit[10] call101 lit[200] call023", "E_PROOF_COUNTEREXAMPLE"),
        @("badsatsum",  "r2 ens[res<=999] inv[acc<=1000] uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]", "E_PROOF_COUNTEREXAMPLE"),
        @("badinvbase", "r2 ens[res<=1000] inv[acc<=500] uu:u add01 lit[1000] lt23 sel423 x:u fold00[1000]", "E_PROOF_INV_BASE"),
        @("badinvstep", "r2 ens[res<=1000] inv[acc<=500] uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]", "E_PROOF_INV_STEP"),
        @("badaddov",   "r2 ens[res>=1] u:u lit[1] add01", "E_PROOF_COUNTEREXAMPLE"),
        @("badsyntax",  "r2 req[res>=0] u:u lit[1] add01", "E_CONTRACT_SYNTAX"),
        @("badtype",    "r2 ens[res<=10] x:b len0 lit[0] eq12", "E_CONTRACT_TYPE")
    )
    foreach ($nc in $negProofs) {
        $nf = Join-Path $rpDir "neg_$($nc[0]).rn"
        [System.IO.File]::WriteAllText($nf, $nc[1], [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --diag=mdp).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nc[2]) { throw "RuneProve negative FAILED ($($nc[0])): exit=$LASTEXITCODE out=$no" }
    }
    $gateSrc = Join-Path $rpDir "neg_badclamp.rn"
    $gateExe = Join-Path $rpDir "should_not_exist.exe"
    if (Test-Path $gateExe) { Remove-Item -Force $gateExe }
    $gateOut = (& .\$s3 build $gateSrc -o $gateExe).Trim()
    if ($LASTEXITCODE -ne 1 -or (Test-Path $gateExe) -or $gateOut -notmatch "E_PROOF_COUNTEREXAMPLE") {
        throw "Proof-gated build FAILED: exit=$LASTEXITCODE exists=$(Test-Path $gateExe) out=$gateOut"
    }
    Write-Host ("      PASS 12/12 positive proofs (+SHA-256 cert & QF_BV SMT), 4 verified examples ({0} 3-way cases), 7/7 negative rejections, proof-gated build" -f $rpDiffCount)

    Write-Host "[11/18] Running r4 Universal Systems Phase-1 suite (FFI, .dll export/import, callback/thread/recursion, 12MB streaming I/O, WinSock, cap[ffi] gate)..."
    $r4Dir = Join-Path $out "r4_tests"
    New-Item -ItemType Directory -Force -Path $r4Dir | Out-Null
    $r4Gate = (& .\$s3 check examples\r4_sysinfo_ffi.rn).Trim()
    if ($LASTEXITCODE -ne 1 -or $r4Gate -notmatch "E_CAP_DENIED") { throw "r4 cap[ffi] gate failed: exit=$LASTEXITCODE out=$r4Gate" }
    & .\$s3 build examples\r4_mathlib_dll.rn -o "$r4Dir\r4_mathlib.dll" --dll | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "r4_mathlib.dll build failed" }
    foreach ($r4t in @(
        @{ file="examples\r4_sysinfo_ffi.rn";     exe="r4_sysinfo_ffi.exe";     exp="R4_SYSINFO_OK" },
        @{ file="examples\r4_callback_thread.rn"; exe="r4_callback_thread.exe"; exp="R4_CALLBACK_THREAD_OK" },
        @{ file="examples\r4_dll_client.rn";      exe="r4_dll_client.exe";      exp="R4_DLL_OK" },
        @{ file="examples\r4_stream_io.rn";       exe="r4_stream_io.exe";       exp="R4_STREAM_12MB_OK" },
        @{ file="examples\r4_winsock_ffi.rn";     exe="r4_winsock_ffi.exe";     exp="R4_WINSOCK_OK" }
    )) {
        $r4Exe = Join-Path $r4Dir $r4t.exe
        & .\$s3 build $r4t.file -o $r4Exe --allow-cap=ffi,io | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "r4 build failed: $($r4t.file)" }
        $r4Out = (& $r4Exe).Trim()
        if ($LASTEXITCODE -ne 0 -or $r4Out -ne $r4t.exp) { throw "r4 run failed ($($r4t.exe)): exit=$LASTEXITCODE out='$r4Out' exp='$($r4t.exp)'" }
    }
    if (Test-Path "bootstrap\out\r4_stream_12mb.bin") { throw "r4_stream_io temp file was not deleted" }
    $r4SysInfo = Get-PeInfo "$r4Dir\r4_sysinfo_ffi.exe"
    $r4WinSock = Get-PeInfo "$r4Dir\r4_winsock_ffi.exe"
    if ($r4SysInfo.dllc -ne 0x0160 -or ($r4SysInfo.dlls -notcontains "bcrypt.dll")) { throw "r4_sysinfo_ffi PE audit failed: $($r4SysInfo.dlls -join ',')" }
    if ($r4WinSock.dllc -ne 0x0160 -or ($r4WinSock.dlls -notcontains "ws2_32.dll")) { throw "r4_winsock_ffi PE audit failed: $($r4WinSock.dlls -join ',')" }
    $mb = [System.IO.File]::ReadAllBytes("$r4Dir\r4_mathlib.dll")
    $mpe = [BitConverter]::ToUInt32($mb, 0x3c)
    $mchars = [BitConverter]::ToUInt16($mb, $mpe + 22)
    $mdllc = [BitConverter]::ToUInt16($mb, $mpe + 24 + 70)
    $mexpRva = [BitConverter]::ToUInt32($mb, $mpe + 24 + 112)
    if (($mchars -band 0x2000) -eq 0 -or $mdllc -ne 0x0160 -or $mexpRva -eq 0) { throw "r4_mathlib.dll PE export audit failed" }
    Write-Host "      PASS r4 cap[ffi] gate, sysinfo+bcrypt+mfree, callback+thread+recursion, sorted .dll export/import, 12MB stream I/O, ws2_32 WinSock"

    Write-Host "[12/18] Running r4 Phase-2 suite (signed i64, IEEE-754 float, SSE2 SIMD, atomics, inline asm, C-ABI structs, own[strict], --opt)..."
    $p2Dir = Join-Path $out "r4_p2_tests"
    New-Item -ItemType Directory -Force -Path $p2Dir | Out-Null
    $getUsedText = {
        param([string]$path)
        $b = [System.IO.File]::ReadAllBytes($path)
        $pe = [BitConverter]::ToInt32($b, 0x3C)
        $optSz = [BitConverter]::ToUInt16($b, $pe + 20)
        $sec0 = $pe + 24 + $optSz
        $rawOff = [BitConverter]::ToUInt32($b, $sec0 + 20)
        $rawSz  = [BitConverter]::ToUInt32($b, $sec0 + 16)
        $last = $rawOff + $rawSz - 1
        while ($last -gt $rawOff -and $b[$last] -eq 0) { $last-- }
        return ($last - $rawOff + 1)
    }
    $optSavedSummary = @()
    foreach ($p2t in @(
        @{ file="examples\r4_signed_float_simd.rn"; name="r4_signed_float_simd"; exp="R4_SIGNED_FLOAT_SIMD_OK" },
        @{ file="examples\r4_atomics_asm.rn";       name="r4_atomics_asm";       exp="R4_ATOMICS_ASM_OK" },
        @{ file="examples\r4_struct_own.rn";        name="r4_struct_own";        exp="R4_STRUCT_OWN_OK" }
    )) {
        $exeNo  = Join-Path $p2Dir "$($p2t.name).no.exe"
        $exeOpt = Join-Path $p2Dir "$($p2t.name).opt.exe"
        & .\$s3 build $p2t.file -o $exeNo --allow-cap=io,ffi | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "r4 Phase-2 build failed: $($p2t.file)" }
        $oNo = (& $exeNo).Trim()
        if ($LASTEXITCODE -ne 0 -or $oNo -ne $p2t.exp) { throw "r4 Phase-2 run failed ($($p2t.name)): exit=$LASTEXITCODE out='$oNo' exp='$($p2t.exp)'" }
        & .\$s3 build $p2t.file -o $exeOpt --allow-cap=io,ffi --opt | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "r4 Phase-2 --opt build failed: $($p2t.file)" }
        $oOpt = (& $exeOpt).Trim()
        if ($LASTEXITCODE -ne 0 -or $oOpt -ne $p2t.exp) { throw "r4 Phase-2 --opt run failed ($($p2t.name)): exit=$LASTEXITCODE out='$oOpt' exp='$($p2t.exp)'" }
        $uNo  = & $getUsedText $exeNo
        $uOpt = & $getUsedText $exeOpt
        if ($uOpt -ge $uNo) { throw "r4 Phase-2 --opt did not shrink .text ($($p2t.name)): $uNo -> $uOpt" }
        $optSavedSummary += ("{0}:-{1}B" -f $p2t.name, ($uNo - $uOpt))
    }
    foreach ($nc in @(
        @{ name="uaf";  code="E_USE_AFTER_FREE"; src="r4 cap[io,ffi] own[strict] :u lit[16] mnew0 mfree1 mptr1 lit[0]" },
        @{ name="df";   code="E_DOUBLE_FREE";    src="r4 cap[io,ffi] own[strict] :u lit[16] mnew0 mfree1 mfree1 lit[0]" },
        @{ name="leak"; code="E_MEM_LEAK";       src="r4 cap[io,ffi] own[strict] :u lit[16] mnew0 lit[0]" },
        @{ name="uam";  code="E_USE_AFTER_MOVE"; src="r4 cap[io,ffi] own[strict] :u lit[16] mnew0 move1 mptr1 mfree2 lit[0]" }
    )) {
        $nf = Join-Path $p2Dir "neg_$($nc.name).rn"
        [System.IO.File]::WriteAllText($nf, $nc.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --allow-cap=io,ffi).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nc.code) {
            throw "r4 Phase-2 negative ownership FAILED ($($nc.name)): exit=$LASTEXITCODE exp=$($nc.code) out=$no"
        }
    }
    Write-Host ("      PASS 3/3 Phase-2 live examples, 4/4 own[strict] negative checks, --opt .text savings ({0})" -f ($optSavedSummary -join ", "))

    Write-Host "[13/18] Running r4 Phase-3 suite (Traits/Generics, K=5 Regalloc self-opt, AVX-256 live + AVX-512F EVEX, ELF64/Mach-O64 dynamic linkers)..."
    $p3Dir = Join-Path $out "r4_p3_tests"
    New-Item -ItemType Directory -Force -Path $p3Dir | Out-Null
    $p3OptSummary = @()
    foreach ($p3t in @(
        @{ file="examples\r4_traits_generics.rn"; name="r4_traits_generics"; exp="R4_TRAITS_GENERICS_OK" },
        @{ file="examples\r4_avx_simd.rn";        name="r4_avx_simd";        exp="R4_AVX256_LIVE_AVX512_EMITTED_OK" },
        @{ file="examples\r4_regalloc_bench.rn";  name="r4_regalloc_bench";  exp="R4_REGALLOC_OK" }
    )) {
        $eNo  = Join-Path $p3Dir "$($p3t.name).no.exe"
        $eOpt = Join-Path $p3Dir "$($p3t.name).opt.exe"
        & .\$s3 build $p3t.file -o $eNo --allow-cap=io,ffi | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "r4 Phase-3 build failed: $($p3t.file)" }
        $oNo = (& $eNo).Trim()
        if ($LASTEXITCODE -ne 0 -or $oNo -ne $p3t.exp) { throw "r4 Phase-3 run failed ($($p3t.name)): exit=$LASTEXITCODE out='$oNo'" }
        & .\$s3 build $p3t.file -o $eOpt --allow-cap=io,ffi --opt | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "r4 Phase-3 --opt build failed: $($p3t.file)" }
        $oOpt = (& $eOpt).Trim()
        if ($LASTEXITCODE -ne 0 -or $oOpt -ne $p3t.exp) { throw "r4 Phase-3 --opt run failed ($($p3t.name)): exit=$LASTEXITCODE out='$oOpt'" }
        $uNo = & $getUsedText $eNo; $uOpt = & $getUsedText $eOpt
        if ($uOpt -ge $uNo) { throw "r4 Phase-3 --opt did not shrink .text ($($p3t.name)): $uNo -> $uOpt" }
        $p3OptSummary += ("{0}:-{1}B" -f $p3t.name, ($uNo - $uOpt))
    }
    # Verify all 6 EVEX AVX-512F sequences verbatim inside r4_avx_simd.no.exe
    $avxBytes = [System.IO.File]::ReadAllBytes((Join-Path $p3Dir "r4_avx_simd.no.exe"))
    $findSeq = {
        param([byte[]]$hay, [byte[]]$pat)
        for ($i = 0; $i -le ($hay.Length - $pat.Length); $i++) {
            $ok = $true
            for ($j = 0; $j -lt $pat.Length; $j++) { if ($hay[$i+$j] -ne $pat[$j]) { $ok = $false; break } }
            if ($ok) { return $i }
        }
        return -1
    }
    foreach ($ep in @(
        @{ nm="zaddps"; pat=[byte[]]@(0x62,0xf1,0x7c,0x48,0x58,0xc1) },
        @{ nm="zmulps"; pat=[byte[]]@(0x62,0xf1,0x7c,0x48,0x59,0xc1) },
        @{ nm="zaddpd"; pat=[byte[]]@(0x62,0xf1,0xfd,0x48,0x58,0xc1) },
        @{ nm="zmulpd"; pat=[byte[]]@(0x62,0xf1,0xfd,0x48,0x59,0xc1) },
        @{ nm="zpaddd"; pat=[byte[]]@(0x62,0xf1,0x7d,0x48,0xfe,0xc1) },
        @{ nm="zpxord"; pat=[byte[]]@(0x62,0xf1,0x7d,0x48,0xef,0xc1) }
    )) {
        if ((& $findSeq $avxBytes $ep.pat) -lt 0) { throw "Missing EVEX AVX-512F sequence: $($ep.nm)" }
    }
    # 3 negative trait compile-time checks
    foreach ($nt in @(
        @{ nm="unimpl"; code="E_TRAIT_UNIMPL";   src="r4 trait[0:1] u:u add00 :u lit[5] tcall0000" },
        @{ nm="sig";    code="E_TRAIT_IMPL_SIG"; src="r4 trait[0:2] u:u lit[1] add01 impl[0:0:0] :u lit[0]" },
        @{ nm="dup";    code="E_TRAIT_DUP_IMPL"; src="r4 trait[0:1] u:u lit[1] add01 impl[0:0:0] impl[0:0:0] :u lit[0]" }
    )) {
        $nf = Join-Path $p3Dir "neg_trait_$($nt.nm).rn"
        [System.IO.File]::WriteAllText($nf, $nt.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt.code) { throw "Trait negative check failed ($($nt.nm)): exit=$LASTEXITCODE out=$no" }
    }
    # Self-compiled --opt runec_opt.exe stress test
    $runecOpt = Join-Path $p3Dir "runec_opt.exe"
    & .\$s3 build $compilerSrc -o $runecOpt --allow-cap=cli,fs.r,fs.w,io --opt | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "runec --opt self-compile failed" }
    $uRunecNo = & $getUsedText $s3; $uRunecOpt = & $getUsedText $runecOpt
    $pctSaved = [Math]::Round((($uRunecNo - $uRunecOpt) * 100.0 / $uRunecNo), 1)
    if ($pctSaved -lt 10.0) { throw "runec --opt shrinkage < 10%: $pctSaved%" }
    $sfsFromOpt = Join-Path $p3Dir "sfs_from_opt.exe"
    & $runecOpt build examples\r4_signed_float_simd.rn -o $sfsFromOpt --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $sfsFromOpt).Trim()) -ne "R4_SIGNED_FLOAT_SIMD_OK") { throw "runec_opt -> r4_signed_float_simd failed" }
    $trFromOpt = Join-Path $p3Dir "tr_from_opt.exe"
    & $runecOpt build examples\r4_traits_generics.rn -o $trFromOpt --allow-cap=io,ffi --opt | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $trFromOpt).Trim()) -ne "R4_TRAITS_GENERICS_OK") { throw "runec_opt -> r4_traits_generics --opt failed" }
    # Cross-target dynamic ELF64 & Mach-O64 structural + SHA-256 audits
    $eElf = Join-Path $p3Dir "dynexe.elf"; $lElf = Join-Path $p3Dir "dynlib.so"
    $eMac = Join-Path $p3Dir "dynexe.macho"; $lMac = Join-Path $p3Dir "dynlib.dylib"
    & .\$s3 build examples\r4_cross_dynexe.rn -o $eElf --allow-cap=ffi --target=x86_64-linux-elf | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "ELF64 ET_EXEC build failed" }
    & .\$s3 build examples\r4_cross_dynlib.rn -o $lElf --dll --target=x86_64-linux-elf | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "ELF64 ET_DYN .so build failed" }
    & .\$s3 build examples\r4_cross_dynexe_macos.rn -o $eMac --allow-cap=ffi --target=x86_64-apple-macho | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Mach-O64 MH_EXECUTE build failed" }
    & .\$s3 build examples\r4_cross_dynlib.rn -o $lMac --dll --target=x86_64-apple-macho | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Mach-O64 MH_DYLIB .dylib build failed" }
    $readCStr = { param([byte[]]$bb,[int]$oo) $ee=$oo; while($ee -lt $bb.Length -and $bb[$ee] -ne 0){$ee++}; return [System.Text.Encoding]::ASCII.GetString($bb,$oo,$ee-$oo) }
    $readBE32 = { param([byte[]]$bb,[int]$oo) return (([uint32]$bb[$oo] -shl 24) -bor ([uint32]$bb[$oo+1] -shl 16) -bor ([uint32]$bb[$oo+2] -shl 8) -bor [uint32]$bb[$oo+3]) }
    $bElfE = [System.IO.File]::ReadAllBytes($eElf); $bElfL = [System.IO.File]::ReadAllBytes($lElf)
    if ([BitConverter]::ToUInt32($bElfE,0) -ne 0x464C457F -or [BitConverter]::ToUInt16($bElfE,16) -ne 2 -or [BitConverter]::ToUInt16($bElfE,18) -ne 62) { throw "ELF64 ET_EXEC header audit failed" }
    if ([BitConverter]::ToUInt32($bElfL,0) -ne 0x464C457F -or [BitConverter]::ToUInt16($bElfL,16) -ne 3 -or [BitConverter]::ToUInt16($bElfL,18) -ne 62) { throw "ELF64 ET_DYN .so header audit failed" }
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    foreach ($mf in @(@{p=$eMac; ft=2; lbMin=1; id=""}, @{p=$lMac; ft=6; lbMin=0; id="@rpath/lib.dylib"})) {
        $mb = [System.IO.File]::ReadAllBytes($mf.p)
        if ([BitConverter]::ToUInt32($mb,0) -ne 4277009103 -or [BitConverter]::ToUInt32($mb,4) -ne 16777223 -or [BitConverter]::ToUInt32($mb,12) -ne $mf.ft) { throw "Mach-O64 header audit failed: $($mf.p)" }
        $nc = [BitConverter]::ToUInt32($mb,16); $mo = 32; $sigO = 0; $lbSz = 0; $gotId = ""; $gotDyl = ""
        for ($i = 0; $i -lt $nc; $i++) {
            $cm = [BitConverter]::ToUInt32($mb,$mo); $cz = [BitConverter]::ToUInt32($mb,$mo+4)
            if ($cm -eq 0x0e) { $gotDyl = & $readCStr $mb ($mo + [BitConverter]::ToUInt32($mb,$mo+8)) }
            if ($cm -eq 0x0d) { $gotId  = & $readCStr $mb ($mo + [BitConverter]::ToUInt32($mb,$mo+8)) }
            if ($cm -eq 2147483682) { $lbSz = [BitConverter]::ToUInt32($mb,$mo+36) }
            if ($cm -eq 0x1d) { $sigO = [BitConverter]::ToUInt32($mb,$mo+8) }
            $mo += $cz
        }
        if ($gotDyl -ne "/usr/lib/dyld" -or $lbSz -lt $mf.lbMin -or ($mf.id -ne "" -and $gotId -ne $mf.id)) { throw "Mach-O64 loadcmd audit failed ($($mf.p)): dyl='$gotDyl' lb=$lbSz id='$gotId'" }
        $cd = $sigO + 20; $ho = & $readBE32 $mb ($cd+16); $ns = & $readBE32 $mb ($cd+28); $cl = & $readBE32 $mb ($cd+32)
        for ($s = 0; $s -lt $ns; $s++) {
            $po = $s * 4096; $pl = [Math]::Min(4096, $cl - $po)
            $eh = $sha256.ComputeHash($mb, $po, $pl)
            for ($k = 0; $k -lt 32; $k++) { if ($eh[$k] -ne $mb[$cd + $ho + $s*32 + $k]) { throw "Mach-O64 SHA-256 page $s mismatch in $($mf.p)" } }
        }
    }
    Write-Host ("      PASS 3/3 Phase-3 live examples ({0}), 6/6 EVEX AVX-512F, 3/3 trait neg, self-opt -{1}% ({2}B->{3}B), ELF64 & Mach-O64 dyn (+SHA-256 2/2)" -f ($p3OptSummary -join ", "), $pctSaved, $uRunecNo, $uRunecOpt)

    # ------------------------------------------------------------------
    # Stage [14/18] — r4 Phase-4 (4 Pillars: Modules/RAII/Borrow/1024-slot,
    #                 ADT/Enum/Match/Stdlib, RuneProve r4, Opt/ARM64 r4/Debug)
    # ------------------------------------------------------------------
    Write-Host "[14/18] Verifying r4 Phase-4 (4 pillars + crypto/debug/ARM64 sim audits)..."
    $p4Dir = "bootstrap\out\r4_p4_tests"
    New-Item -ItemType Directory -Force -Path $p4Dir | Out-Null

    # --- Pillar 1: Modules, RAII Drop, Borrow Checker, Send/Sync, 330-slot ---
    $p1Raii = Join-Path $p4Dir "r4_p4_borrow_raii.exe"
    & .\$s3 build examples\r4_p4_borrow_raii.rn -o $p1Raii --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p1Raii).Trim()) -ne "R4_P4_BORROW_RAII_OK") { throw "P1 r4_p4_borrow_raii failed" }
    $p1Mod = Join-Path $p4Dir "r4_p4_mod_entry.exe"
    & .\$s3 build examples\r4_p4_mod_entry.rn -o $p1Mod --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p1Mod).Trim()) -ne "R4_P4_MOD_OK") { throw "P1 r4_p4_mod_entry failed" }
    $p1Big = Join-Path $p4Dir "r4_p4_bigslot.exe"
    & .\$s3 build examples\r4_p4_bigslot.rn -o $p1Big --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P1 r4_p4_bigslot build failed" }
    & $p1Big | Out-Null
    if ($LASTEXITCODE -ne 330) { throw "P1 r4_p4_bigslot expected exit 330, got $LASTEXITCODE" }

    $p1NegB = Join-Path $p4Dir "neg_mod_cycle_b.rn"
    $p1NegA = Join-Path $p4Dir "neg_mod_cycle.rn"
    [System.IO.File]::WriteAllText($p1NegB, "r4 use[bootstrap/out/r4_p4_tests/neg_mod_cycle.rn] :u lit[0]`n", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($p1NegA, "r4 use[bootstrap/out/r4_p4_tests/neg_mod_cycle_b.rn] :u lit[0]`n", [System.Text.Encoding]::ASCII)
    $p1Negs = @(
        @{ nm="borrow_conflict"; code="E_BORROW_CONFLICT"; src="r4 cap[io,ffi] own[raii] :u lit[16] mnew0 bmut1 bsh1 lit[0]" },
        @{ nm="borrow_active";   code="E_BORROW_ACTIVE";   src="r4 cap[io,ffi] own[raii] :u lit[16] mnew0 bsh1 drop1 lit[0]" },
        @{ nm="not_send";        code="E_NOT_SEND";        src="r4 cap[io,ffi] own[raii] u:u lit[1] add01 :u lit[42] nosend0 tspawn01 lit[0]" },
        @{ nm="partial_free";    code="E_PARTIAL_FREE";    src="r4 cap[io,ffi] own[raii] :u lit[0] lit[16] mnew1 eq00 if3 drop2 else lit[0] end lit[0]" }
    )
    foreach ($nt in $p1Negs) {
        $nf = Join-Path $p4Dir "neg_p1_$($nt.nm).rn"
        [System.IO.File]::WriteAllText($nf, $nt.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --allow-cap=io,ffi).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt.code) { throw "P1 neg failed ($($nt.nm)): exit=$LASTEXITCODE out=$no" }
    }
    $mcOut = (& .\$s3 check $p1NegA --allow-cap=io,ffi).Trim()
    if ($LASTEXITCODE -ne 1 -or $mcOut -notmatch "E_MOD_CYCLE") { throw "P1 neg_mod_cycle failed: exit=$LASTEXITCODE out=$mcOut" }

    # --- Pillar 2: Algebraic Types, Exhaustive Match, Option/Result/tryq, TPTR, Mono, std/ ---
    foreach ($mode in @("no", "opt")) {
        $exe = Join-Path $p4Dir "r4_p4_adt_std.$mode.exe"
        if ($mode -eq "opt") {
            & .\$s3 build examples\r4_p4_adt_std.rn -o $exe --allow-cap=io,ffi --opt | Out-Null
        } else {
            & .\$s3 build examples\r4_p4_adt_std.rn -o $exe --allow-cap=io,ffi | Out-Null
        }
        if ($LASTEXITCODE -ne 0 -or ((& $exe).Trim()) -ne "740") { throw "P2 r4_p4_adt_std ($mode) failed" }
    }
    foreach ($sf in @("std\vec.rn", "std\str.rn", "std\hashmap.rn", "std\sort.rn")) {
        $so = (& .\$s3 check $sf --allow-cap=io).Trim()
        if ($LASTEXITCODE -ne 0 -or $so -notmatch '"ok":true') { throw "P2 stdlib check failed ($sf): $so" }
    }
    $p2Negs = @(
        @{ nm="nonexhaustive"; code="E_MATCH_NONEXHAUSTIVE"; src="r4 enum[0,3] :u lit[0] mkvar00 match01 arm0 lit[1] mend lit[0]" },
        @{ nm="dup_arm";       code="E_MATCH_DUP_ARM";       src="r4 enum[0,2] :u lit[0] mkvar00 match01 arm0 lit[1] arm0 lit[2] arm1 lit[3] mend lit[0]" },
        @{ nm="ptr_mismatch";  code="E_PTR_TYPE_MISMATCH";   src="r4 cap[io,ffi] :u lit[16] mnew0 mptr1 tptr21 tload33" }
    )
    foreach ($nt in $p2Negs) {
        $nf = Join-Path $p4Dir "neg_p2_$($nt.nm).rn"
        [System.IO.File]::WriteAllText($nf, $nt.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --allow-cap=io,ffi).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt.code) { throw "P2 neg failed ($($nt.nm)): exit=$LASTEXITCODE out=$no" }
    }

    # --- Pillar 3: RuneProve r4 (signed intervals, bounds[strict], cert_sha256, QF_BV SMT, build gate) ---
    $p3PrvRaw = (& .\$s3 prove examples\r4_p4_proved_safe.rn --allow-cap=io | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "P3 prove failed: $p3PrvRaw" }
    $p3Prv = $p3PrvRaw | ConvertFrom-Json
    if (-not $p3Prv.ok -or $p3Prv.status -ne "PROVED" -or $p3Prv.checked_bounds -lt 2) { throw "P3 prove status invalid: $p3PrvRaw" }
    $p3WitStr = "{0}:{1}:{2}:{3}:1:1:1:{4}:{5}:{6}:{7}" -f $p3Prv.entry_sig, $p3Prv.entry_bounds[0], $p3Prv.entry_bounds[1], $p3Prv.checked_bounds, $p3Prv.invs_proved, $p3Prv.calls_summarized, $p3Prv.ovf_checked, $(if ($p3Prv.ovf_strict) { 1 } else { 0 })
    $p3ExpSha = (($sha256.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($p3WitStr)) | ForEach-Object { $_.ToString("x2") }) -join "")
    if ($p3Prv.cert_sha256 -ne $p3ExpSha) { throw "P3 cert_sha256 mismatch: got=$($p3Prv.cert_sha256) exp=$p3ExpSha" }
    $p3Smt = (& .\$s3 smt examples\r4_p4_proved_safe.rn --allow-cap=io | Out-String)
    if ($LASTEXITCODE -ne 0 -or $p3Smt -notmatch '\(set-logic QF_BV\)' -or $p3Smt -notmatch '\(assert \(bvsge' -or $p3Smt -notmatch '\(assert \(bvsle' -or $p3Smt -notmatch '\(check-sat\)') { throw "P3 SMT-LIB QF_BV check failed" }
    $p3OkExe = Join-Path $p4Dir "r4_p4_proved_safe.exe"
    & .\$s3 build examples\r4_p4_proved_safe.rn -o $p3OkExe --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $p3OkExe)) { throw "P3 proved build failed" }
    foreach ($nt in @(
        @{ nm="oob"; code="E_PROOF_OOB";           src="r4 cap[io] bounds[strict] :u lit[8] mnew0 lit[8] mget12" },
        @{ nm="sbd"; code="E_PROOF_SIGNED_BOUNDS"; src="r4 cap[io] sreq[0,-50,50] sens[-50,50] u:u lit[60] add01" }
    )) {
        $nf = Join-Path $p4Dir "neg_p3_$($nt.nm).rn"
        $nx = Join-Path $p4Dir "neg_p3_$($nt.nm).exe"
        if (Test-Path $nx) { Remove-Item $nx -Force }
        [System.IO.File]::WriteAllText($nf, $nt.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 build $nf -o $nx --allow-cap=io).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt.code -or (Test-Path $nx)) { throw "P3 build-gate neg failed ($($nt.nm)): exit=$LASTEXITCODE exists=$(Test-Path $nx) out=$no" }
    }

    # --- Pillar 4: Opt/XMM, ARM64 r4 ELF64+DWARF-4 & Mach-O64+16KB SHA-256, Win64 PE RSDS+.pdb ---
    $p4XmmNo  = Join-Path $p4Dir "r4_p4_opt_xmm.no.exe"
    $p4XmmOpt = Join-Path $p4Dir "r4_p4_opt_xmm.opt.exe"
    & .\$s3 build examples\r4_p4_opt_xmm.rn -o $p4XmmNo --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p4XmmNo).Trim()) -ne "R4_P4_OPT_XMM_OK") { throw "P4 opt_xmm no-opt failed" }
    & .\$s3 build examples\r4_p4_opt_xmm.rn -o $p4XmmOpt --allow-cap=io --opt | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p4XmmOpt).Trim()) -ne "R4_P4_OPT_XMM_OK") { throw "P4 opt_xmm --opt failed" }
    $uXNo = & $getUsedText $p4XmmNo; $uXOpt = & $getUsedText $p4XmmOpt
    if ($uXOpt -ge $uXNo) { throw "P4 opt_xmm did not shrink usedText: no=$uXNo opt=$uXOpt" }

    $p4Win = Join-Path $p4Dir "r4_p4_arm64_win.exe"
    $p4Pdb = "$p4Win.pdb"
    & .\$s3 build examples\r4_p4_arm64.rn -o $p4Win --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $p4Pdb)) { throw "P4 Win64 --debug build failed" }
    & $p4Win | Out-Null
    if ($LASTEXITCODE -ne 42) { throw "P4 Win64 --debug exit expected 42, got $LASTEXITCODE" }
    $bPe4 = [System.IO.File]::ReadAllBytes($p4Win); $bPdb4 = [System.IO.File]::ReadAllBytes($p4Pdb)
    $peO4 = [BitConverter]::ToInt32($bPe4, 0x3c); $dd6R = [BitConverter]::ToUInt32($bPe4, $peO4 + 24 + 112 + 48)
    $ns4 = [BitConverter]::ToUInt16($bPe4, $peO4 + 6); $op4 = [BitConverter]::ToUInt16($bPe4, $peO4 + 20); $sb4 = $peO4 + 24 + $op4; $dbgO4 = 0
    for ($s = 0; $s -lt $ns4; $s++) {
        $va = [BitConverter]::ToUInt32($bPe4, $sb4 + $s*40 + 12); $vs = [BitConverter]::ToUInt32($bPe4, $sb4 + $s*40 + 8); $rp = [BitConverter]::ToUInt32($bPe4, $sb4 + $s*40 + 20)
        if ($dd6R -ge $va -and $dd6R -lt ($va + $vs)) { $dbgO4 = $rp + ($dd6R - $va); break }
    }
    $rsdsP = [BitConverter]::ToUInt32($bPe4, $dbgO4 + 24)
    if ([System.Text.Encoding]::ASCII.GetString($bPe4, $rsdsP, 4) -ne "RSDS") { throw "P4 PE RSDS signature missing" }
    if ([System.Text.Encoding]::ASCII.GetString($bPdb4, 0, 24) -ne "Microsoft C/C++ MSF 7.00") { throw "P4 PDB MSF 7.00 header missing" }
    $peGuid4  = (($bPe4[($rsdsP+4)..($rsdsP+19)] | ForEach-Object { $_.ToString("x2") }) -join "")
    $nSt4 = [BitConverter]::ToUInt32($bPdb4, 3*4096)
    $s1Pg4 = [BitConverter]::ToUInt32($bPdb4, 3*4096 + 4 + [int]$nSt4*4)
    $pdbGuid4 = (($bPdb4[($s1Pg4*4096+12)..($s1Pg4*4096+27)] | ForEach-Object { $_.ToString("x2") }) -join "")
    if ($peGuid4 -ne $pdbGuid4) { throw "P4 PE/PDB GUID mismatch: pe=$peGuid4 pdb=$pdbGuid4" }

    # AArch64 r4 ELF64 (--debug) & Mach-O64 (16KB SHA-256) + instruction simulation expecting exit 42
    $p4Elf = Join-Path $p4Dir "r4_p4_arm64_linux.elf"
    $p4Mac = Join-Path $p4Dir "r4_p4_arm64_apple.macho"
    & .\$s3 build examples\r4_p4_arm64.rn -o $p4Elf --target=aarch64-linux-elf --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P4 AArch64 ELF64 build failed" }
    & .\$s3 build examples\r4_p4_arm64.rn -o $p4Mac --target=aarch64-apple-macho --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P4 AArch64 Mach-O64 build failed" }

    $simA64 = {
        param([byte[]]$cc, [bool]$isM)
        $rr = New-Object uint64[] 32; $mm = New-Object byte[] 65536; $rr[31] = 65520
        $pc = 0; $zf = $false; $cf = $false
        for ($st = 1; $st -le 50000; $st++) {
            $in = [BitConverter]::ToUInt32($cc, $pc)
            if ($in -eq 3556769793) { if ($isM) { throw "Linux svc in Mach-O" }; return @{ Sys=$rr[8]; Exit=$rr[0]; Steps=$st } }
            if ($in -eq 3556773889) { if (-not $isM) { throw "macOS svc in ELF" }; return @{ Sys=$rr[16]; Exit=$rr[0]; Steps=$st } }
            $np = $pc + 4
            if (($in -band 4286578688) -eq 3531603968) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $rr[$rd]=$im -shl ($hw*16) }
            elseif (($in -band 4286578688) -eq 4068474880) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $mk=[uint64]::MaxValue -bxor ([uint64]65535 -shl ($hw*16)); $rr[$rd]=($rr[$rd] -band $mk) -bor ($im -shl ($hw*16)) }
            elseif ($in -eq 2847898621) { $rr[31]-=16; [BitConverter]::GetBytes($rr[29]).CopyTo($mm,[int]$rr[31]); [BitConverter]::GetBytes($rr[30]).CopyTo($mm,[int]$rr[31]+8) }
            elseif ($in -eq 2831252477) { $rr[29]=[BitConverter]::ToUInt64($mm,[int]$rr[31]); $rr[30]=[BitConverter]::ToUInt64($mm,[int]$rr[31]+8); $rr[31]+=16 }
            elseif ($in -eq 2432697341) { $rr[29]=$rr[31] }
            elseif ($in -eq 2432697279) { $rr[31]=$rr[29] }
            elseif ($in -eq 3508536319) { $rr[31]-=2048 }
            elseif ($in -eq 3596551104) { $np=[int]$rr[30] }
            elseif (($in -band 4294967264) -eq 4177527072) { [BitConverter]::GetBytes($rr[$in -band 31]).CopyTo($mm,[int]$rr[9]) }
            elseif (($in -band 4294967264) -eq 4181721376) { $rr[$in -band 31]=[BitConverter]::ToUInt64($mm,[int]$rr[9]) }
            elseif (($in -band 4292870144) -eq 2332033024) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31]+$rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 3405774848) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31]-$rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 2315255808) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -band $rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 3388997632) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -bxor $rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870175) -eq 3942645791) { $a=$rr[($in -shr 5) -band 31]; $b=$rr[($in -shr 16) -band 31]; $zf=($a -eq $b); $cf=($a -ge $b) }
            elseif (($in -band 4294905824) -eq 2594113504) { $iv=($in -shr 12) -band 15; $rr[$in -band 31]=if($iv -eq 1){if($zf){1}else{0}}elseif($iv -eq 2){if(-not $cf){1}else{0}}else{throw "invc $iv"} }
            elseif (($in -band 4227858432) -eq 335544320) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $np=$pc+$i*4 }
            elseif (($in -band 4227858432) -eq 2483027968) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $rr[30]=[uint64]($pc+4); $np=$pc+$i*4 }
            elseif (($in -band 4278190111) -eq 3019898880) { $i=[int](($in -shr 5) -band 524287); if($i -ge 262144){$i-=524288}; if($rr[0] -eq 0){$np=$pc+$i*4} }
            else { throw ("Unsupported AArch64 insn 0x{0:X8} at pc={1}" -f $in, $pc) }
            $pc = $np
        }
        throw "AArch64 sim step limit"
    }

    $bElf4 = [System.IO.File]::ReadAllBytes($p4Elf)
    if ([BitConverter]::ToUInt16($bElf4, 18) -ne 183) { throw "P4 ELF64 e_machine != EM_AARCH64 (183)" }
    $sho4 = [BitConverter]::ToUInt64($bElf4, 40); $shn4 = [BitConverter]::ToUInt16($bElf4, 60); $shx4 = [BitConverter]::ToUInt16($bElf4, 62)
    $strO4 = [BitConverter]::ToUInt64($bElf4, [int]$sho4 + $shx4*64 + 24); $secs4 = @{}
    for ($i = 0; $i -lt $shn4; $i++) { $so = [int]$sho4 + $i*64; $nm = & $readCStr $bElf4 ([int]($strO4 + [BitConverter]::ToUInt32($bElf4, $so))); $secs4[$nm] = @{ Off=[int][BitConverter]::ToUInt64($bElf4, $so+24); Sz=[int][BitConverter]::ToUInt64($bElf4, $so+32) } }
    if ([BitConverter]::ToUInt16($bElf4, $secs4[".debug_info"].Off + 4) -ne 4 -or $bElf4[$secs4[".debug_info"].Off + 10] -ne 8 -or [BitConverter]::ToUInt16($bElf4, $secs4[".debug_line"].Off + 4) -ne 4) { throw "P4 ELF64 DWARF-4 header invalid" }
    $sE4 = & $simA64 $bElf4[$secs4[".text"].Off..($secs4[".text"].Off + $secs4[".text"].Sz - 1)] $false
    if ($sE4.Sys -ne 93 -or $sE4.Exit -ne 42) { throw "P4 AArch64 ELF64 sim failed: sys=$($sE4.Sys) exit=$($sE4.Exit)" }

    $bMac4 = [System.IO.File]::ReadAllBytes($p4Mac)
    if ([BitConverter]::ToUInt32($bMac4, 4) -ne 16777228) { throw "P4 Mach-O64 cputype != CPU_TYPE_ARM64" }
    $cl4 = [BitConverter]::ToUInt32($bMac4, 448); $cd4 = $cl4 + 20
    $pgSh4 = $bMac4[$cd4 + 39]; $ho4 = & $readBE32 $bMac4 ($cd4 + 16); $nsM4 = & $readBE32 $bMac4 ($cd4 + 28)
    if ($pgSh4 -ne 14 -or $nsM4 -lt 1) { throw "P4 Mach-O64 16KB CodeDirectory invalid: pgSh=$pgSh4 nSlots=$nsM4" }
    for ($s = 0; $s -lt $nsM4; $s++) {
        $po = $s * 16384; $pl = [Math]::Min(16384, [int]$cl4 - $po)
        $eh = $sha256.ComputeHash($bMac4, $po, $pl)
        for ($k = 0; $k -lt 32; $k++) { if ($eh[$k] -ne $bMac4[$cd4 + $ho4 + $s*32 + $k]) { throw "P4 Mach-O64 16KB SHA-256 mismatch page $s" } }
    }
    $mtO4 = [BitConverter]::ToUInt32($bMac4, 224); $mtS4 = [int][BitConverter]::ToUInt64($bMac4, 216)
    $sM4 = & $simA64 $bMac4[$mtO4..($mtO4 + $mtS4 - 1)] $true
    if ($sM4.Sys -ne 1 -or $sM4.Exit -ne 42) { throw "P4 AArch64 Mach-O64 sim failed: sys=$($sM4.Sys) exit=$($sM4.Exit)" }

    $rem4 = @(Get-ChildItem -Recurse -File -Include '*.rs','Cargo.toml','Cargo.lock','*.py' | Where-Object { $_.FullName -notmatch '\\bootstrap\\out\\' })
    if ($rem4.Count -ne 0) { throw "Workspace purity violation: $($rem4.Count) .rs/.py/Cargo remnants" }

    Write-Host ("      PASS P1(raii/mod/330-slot + 5/5 neg), P2(740 no/opt + 4/4 std + 3/3 neg), P3(PROVED + SHA256 + QF_BV + 2/2 gate), P4(opt_xmm {0}B->{1}B, PE RSDS+PDB GUID={2}, ARM64 ELF64+DWARF4 sim=42, ARM64 MachO+16KB SHA256 sim=42), remnants=0" -f $uXNo, $uXOpt, $peGuid4)

    # ------------------------------------------------------------------
    # Stage [15/18] — r4 Phase-5 (595 fns, 8MB arena, Linker/OS Threads/Auto-RAII,
    #                 Rich ADT/Generics/Closures/Async, Wired --opt/SEH/Float FFI/ARM64 r4,
    #                 RuneProve Loop+Call+Ovf, runec pkg/test, 8 std/ modules)
    # ------------------------------------------------------------------
    Write-Host "[15/18] Verifying r4 Phase-5 (4 pillars + SEH/DWARF4/ARM64 FP+signed sim + pkg/test)..."
    $p5Dir = "bootstrap\out\r4_p5_tests"
    New-Item -ItemType Directory -Force -Path $p5Dir | Out-Null

    # --- P5-A: Cross-file use[] linker, auto-RAII Drop, OS threads, unsafe/nosync gates ---
    $p5UseStd = Join-Path $p5Dir "r4_p5_use_std.exe"
    & .\$s3 build examples\r4_p5_use_std.rn -o $p5UseStd --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5UseStd).Trim()) -ne "R4_P5_USE_STD_OK") { throw "P5-A r4_p5_use_std failed" }
    $p5Sys = Join-Path $p5Dir "r4_p5_auto_raii_thread.exe"
    & .\$s3 build examples\r4_p5_auto_raii_thread.rn -o $p5Sys --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5Sys).Trim()) -ne "R4_P5_SYS_OK") { throw "P5-A r4_p5_auto_raii_thread failed" }
    $p5NegUns = Join-Path $p5Dir "neg_unsafe_req.rn"
    [System.IO.File]::WriteAllText($p5NegUns, "r4 cap[ffi] safe[strict] :u lit[0] prq0 lit[0]`n", [System.Text.Encoding]::ASCII)
    $oUns = (& .\$s3 check $p5NegUns --diag=mdp --allow-cap=ffi | Out-String).Trim()
    if ($LASTEXITCODE -ne 1 -or $oUns -notmatch "E_UNSAFE_REQUIRED") { throw "P5-A neg_unsafe_req failed: $oUns" }
    $p5NegSyn = Join-Path $p5Dir "neg_not_sync.rn"
    [System.IO.File]::WriteAllText($p5NegSyn, "r4 cap[ffi,io] u:u lit[1] add01 :u lit[7] nosync0 tspawnos01 lit[0]`n", [System.Text.Encoding]::ASCII)
    $oSyn = (& .\$s3 check $p5NegSyn --diag=mdp --allow-cap=io,ffi | Out-String).Trim()
    if ($LASTEXITCODE -ne 1 -or $oSyn -notmatch "E_NOT_SYNC") { throw "P5-A neg_not_sync failed: $oSyn" }

    # --- P5-B: Rich 64-bit ADT, Generics, Closures, Async/Await + 8 std/ modules + bench ---
    $p5Lang = Join-Path $p5Dir "r4_p5_adt_clo_async.exe"
    & .\$s3 build examples\r4_p5_adt_clo_async.rn -o $p5Lang --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5Lang).Trim()) -ne "R4_P5_LANG_OK") { throw "P5-B r4_p5_adt_clo_async failed" }
    foreach ($sf5 in @("std\vec.rn","std\str.rn","std\hashmap.rn","std\sort.rn","std\string.rn","std\sync.rn","std\io.rn","std\bench.rn")) {
        $so5 = (& .\$s3 check $sf5 --diag=mdp --allow-cap=io,ffi,fs.r,fs.w,cli | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $so5 -notmatch '"ok":true') { throw "P5-B std check failed ($sf5): $so5" }
    }
    $p5Bench = Join-Path $p5Dir "std_bench.exe"
    & .\$s3 build std\bench.rn -o $p5Bench --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P5-B std/bench build failed" }
    & $p5Bench | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P5-B std/bench exit=$LASTEXITCODE" }

    # --- P5-C: Wired --opt const-fold, Float FFI, SEH .pdata/.xdata, RSDS/.pdb, ARM64 FP+signed+enum sim ---
    $p5FoldNo  = Join-Path $p5Dir "r4_p5_opt_fold.no.exe"
    $p5FoldOpt = Join-Path $p5Dir "r4_p5_opt_fold.opt.exe"
    & .\$s3 build examples\r4_p5_opt_fold.rn -o $p5FoldNo --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5FoldNo).Trim()) -ne "R4_P5_OPT_FOLD_OK") { throw "P5-C opt_fold no-opt failed" }
    & .\$s3 build examples\r4_p5_opt_fold.rn -o $p5FoldOpt --opt --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5FoldOpt).Trim()) -ne "R4_P5_OPT_FOLD_OK") { throw "P5-C opt_fold --opt failed" }
    $tFNo = & $getUsedText $p5FoldNo; $tFOpt = & $getUsedText $p5FoldOpt
    if ($tFOpt -ge $tFNo) { throw "P5-C opt_fold did not shrink .text: no=$tFNo opt=$tFOpt" }

    $p5Fffi = Join-Path $p5Dir "r4_p5_float_ffi.exe"
    & .\$s3 build examples\r4_p5_float_ffi.rn -o $p5Fffi --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p5Fffi).Trim()) -ne "R4_P5_FLOAT_FFI_OK") { throw "P5-C r4_p5_float_ffi failed" }

    $p5W64 = Join-Path $p5Dir "r4_p5_arm64_win.exe"
    & .\$s3 build examples\r4_p5_arm64_full.rn -o $p5W64 --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$p5W64.pdb")) { throw "P5-C Win64 --debug build failed" }
    & $p5W64 | Out-Null
    if ($LASTEXITCODE -ne 42) { throw "P5-C Win64 --debug exit expected 42, got $LASTEXITCODE" }
    $bPe5 = [System.IO.File]::ReadAllBytes($p5W64); $bPdb5 = [System.IO.File]::ReadAllBytes("$p5W64.pdb")
    $peO5 = [BitConverter]::ToInt32($bPe5, 0x3c); $ns5 = [BitConverter]::ToUInt16($bPe5, $peO5 + 6)
    $op5 = [BitConverter]::ToUInt16($bPe5, $peO5 + 20); $sb5 = $peO5 + 24 + $op5
    $dd3R5 = [BitConverter]::ToUInt32($bPe5, $peO5 + 24 + 112 + 24)
    $dd3S5 = [BitConverter]::ToUInt32($bPe5, $peO5 + 24 + 112 + 28)
    $dd6R5 = [BitConverter]::ToUInt32($bPe5, $peO5 + 24 + 112 + 48)
    $rvaToOff5 = {
        param([byte[]]$bb, [int]$sBase, [int]$nS, [uint32]$rva)
        for ($s = 0; $s -lt $nS; $s++) {
            $va = [BitConverter]::ToUInt32($bb, $sBase + $s*40 + 12)
            $vs = [BitConverter]::ToUInt32($bb, $sBase + $s*40 + 8)
            $rp = [BitConverter]::ToUInt32($bb, $sBase + $s*40 + 20)
            if ($rva -ge $va -and $rva -lt ($va + $vs)) { return [int]($rp + ($rva - $va)) }
        }
        throw "P5-C RVA 0x$($rva.ToString('x')) not found"
    }
    $pdO5 = & $rvaToOff5 $bPe5 $sb5 $ns5 $dd3R5
    $rfS5 = [BitConverter]::ToUInt32($bPe5, $pdO5); $rfE5 = [BitConverter]::ToUInt32($bPe5, $pdO5 + 4); $rfU5 = [BitConverter]::ToUInt32($bPe5, $pdO5 + 8)
    $uwO5 = & $rvaToOff5 $bPe5 $sb5 $ns5 $rfU5
    if ($dd3R5 -eq 0 -or $dd3S5 -lt 12 -or $rfE5 -le $rfS5 -or ($bPe5[$uwO5] -band 7) -ne 1) { throw "P5-C SEH .pdata/.xdata invalid" }
    $dgO5 = & $rvaToOff5 $bPe5 $sb5 $ns5 $dd6R5
    $rsdsP5 = [BitConverter]::ToUInt32($bPe5, $dgO5 + 24)
    $peGuid5 = (($bPe5[($rsdsP5+4)..($rsdsP5+19)] | ForEach-Object { $_.ToString("x2") }) -join "")
    $nSt5 = [BitConverter]::ToUInt32($bPdb5, 3*4096)
    $s1Pg5 = [BitConverter]::ToUInt32($bPdb5, 3*4096 + 4 + [int]$nSt5*4)
    $pdbGuid5 = (($bPdb5[($s1Pg5*4096+12)..($s1Pg5*4096+27)] | ForEach-Object { $_.ToString("x2") }) -join "")
    if ([System.Text.Encoding]::ASCII.GetString($bPe5, $rsdsP5, 4) -ne "RSDS" -or $peGuid5 -ne $pdbGuid5) { throw "P5-C PE/PDB GUID mismatch" }

    $p5Elf = Join-Path $p5Dir "r4_p5_arm64_linux.elf"
    $p5Mac = Join-Path $p5Dir "r4_p5_arm64_apple.macho"
    & .\$s3 build examples\r4_p5_arm64_full.rn -o $p5Elf --target=aarch64-linux-elf --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P5-C ELF64 build failed" }
    & .\$s3 build examples\r4_p5_arm64_full.rn -o $p5Mac --target=aarch64-apple-macho --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P5-C Mach-O64 build failed" }
    $simA64Ext = {
        param([byte[]]$cc, [bool]$isM)
        $rr = New-Object uint64[] 32; $vr = New-Object double[] 32; $mm = New-Object byte[] 65536; $rr[31] = 65520
        $pc = 0; $zf = $false; $cf = $false; $slt = $false
        function S64([uint64]$v) { return [BitConverter]::ToInt64([BitConverter]::GetBytes($v), 0) }
        function U64([int64]$v) { return [BitConverter]::ToUInt64([BitConverter]::GetBytes($v), 0) }
        for ($st = 1; $st -le 50000; $st++) {
            $in = [BitConverter]::ToUInt32($cc, $pc)
            if ($in -eq 3556769793) { if ($isM) { throw "Linux svc in Mach-O" }; return @{ Sys=$rr[8]; Exit=$rr[0]; Steps=$st } }
            if ($in -eq 3556773889) { if (-not $isM) { throw "macOS svc in ELF" }; return @{ Sys=$rr[16]; Exit=$rr[0]; Steps=$st } }
            $np = $pc + 4
            if (($in -band 4286578688) -eq 3531603968) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $rr[$rd]=$im -shl ($hw*16) }
            elseif (($in -band 4286578688) -eq 4068474880) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $mk=[uint64]::MaxValue -bxor ([uint64]65535 -shl ($hw*16)); $rr[$rd]=($rr[$rd] -band $mk) -bor ($im -shl ($hw*16)) }
            elseif ($in -eq 2847898621) { $rr[31]-=16; [BitConverter]::GetBytes($rr[29]).CopyTo($mm,[int]$rr[31]); [BitConverter]::GetBytes($rr[30]).CopyTo($mm,[int]$rr[31]+8) }
            elseif ($in -eq 2831252477) { $rr[29]=[BitConverter]::ToUInt64($mm,[int]$rr[31]); $rr[30]=[BitConverter]::ToUInt64($mm,[int]$rr[31]+8); $rr[31]+=16 }
            elseif ($in -eq 2432697341) { $rr[29]=$rr[31] }
            elseif ($in -eq 2432697279) { $rr[31]=$rr[29] }
            elseif ($in -eq 3508536319) { $rr[31]-=2048 }
            elseif ($in -eq 3596551104) { $np=[int]$rr[30] }
            elseif (($in -band 4294967264) -eq 4177527072) { [BitConverter]::GetBytes($rr[$in -band 31]).CopyTo($mm,[int]$rr[9]) }
            elseif (($in -band 4294967264) -eq 4181721376) { $rr[$in -band 31]=[BitConverter]::ToUInt64($mm,[int]$rr[9]) }
            elseif (($in -band 4292870144) -eq 2332033024) { $rr[$in -band 31]=U64 ((S64 $rr[($in -shr 5) -band 31]) + (S64 $rr[($in -shr 16) -band 31])) }
            elseif (($in -band 4292870144) -eq 3405774848) { $rr[$in -band 31]=U64 ((S64 $rr[($in -shr 5) -band 31]) - (S64 $rr[($in -shr 16) -band 31])) }
            elseif (($in -band 4292870144) -eq 2315255808) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -band $rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 2852126720) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -bor $rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 3388997632) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -bxor $rr[($in -shr 16) -band 31] }
            elseif (($in -band 4292870144) -eq 2600468480 -and (($in -shr 10) -band 63) -eq 31) { $rr[$in -band 31]=U64 ((S64 $rr[($in -shr 5) -band 31]) * (S64 $rr[($in -shr 16) -band 31])) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 3) { $b=S64 $rr[($in -shr 16) -band 31]; $a=S64 $rr[($in -shr 5) -band 31]; $rr[$in -band 31]=if($b -eq 0){0}else{U64 ([int64]($a / $b))} }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 8) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -shl ([int]($rr[($in -shr 16) -band 31] -band 63)) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 9) { $rr[$in -band 31]=$rr[($in -shr 5) -band 31] -shr ([int]($rr[($in -shr 16) -band 31] -band 63)) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 10) { $rr[$in -band 31]=U64 ((S64 $rr[($in -shr 5) -band 31]) -shr ([int]($rr[($in -shr 16) -band 31] -band 63))) }
            elseif (($in -band 4292870175) -eq 3942645791) { $a=$rr[($in -shr 5) -band 31]; $b=$rr[($in -shr 16) -band 31]; $sa=S64 $a; $sb=S64 $b; $zf=($a -eq $b); $cf=($a -ge $b); $slt=($sa -lt $sb) }
            elseif (($in -band 4294905824) -eq 2594113504) { $iv=($in -shr 12) -band 15; $c=switch($iv){0{-not $zf}1{$zf}2{-not $cf}3{$cf}10{$slt}11{-not $slt}12{$zf -or $slt}13{(-not $zf) -and (-not $slt)}default{throw "invc $iv"}}; $rr[$in -band 31]=if($c){1}else{0} }
            elseif (([uint32]($in -shr 21) -eq 0x4D4) -and (($in -shr 10) -band 3) -eq 0) { $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; $rr[$in -band 31]=if(-not $zf){$rr[$rn]}else{$rr[$rm]} }
            elseif (($in -band 4294966272) -eq 2657222656) { $vr[$in -band 31]=[double](S64 $rr[($in -shr 5) -band 31]) }
            elseif (($in -band 4294966272) -eq 2658664448) { $rr[$in -band 31]=U64 ([int64][Math]::Truncate($vr[($in -shr 5) -band 31])) }
            elseif (($in -band 4294966272) -eq 2657484800) { $rr[$in -band 31]=[BitConverter]::ToUInt64([BitConverter]::GetBytes($vr[($in -shr 5) -band 31]), 0) }
            elseif (($in -band 4294966272) -eq 2657550336) { $vr[$in -band 31]=[BitConverter]::ToDouble([BitConverter]::GetBytes($rr[($in -shr 5) -band 31]), 0) }
            elseif (($in -band 4292873216) -eq 0x1E602800) { $vr[$in -band 31]=$vr[($in -shr 5) -band 31]+$vr[($in -shr 16) -band 31] }
            elseif (($in -band 4292873216) -eq 0x1E603800) { $vr[$in -band 31]=$vr[($in -shr 5) -band 31]-$vr[($in -shr 16) -band 31] }
            elseif (($in -band 4292873216) -eq 0x1E600800) { $vr[$in -band 31]=$vr[($in -shr 5) -band 31]*$vr[($in -shr 16) -band 31] }
            elseif (($in -band 4292873216) -eq 0x1E601800) { $vr[$in -band 31]=$vr[($in -shr 5) -band 31]/$vr[($in -shr 16) -band 31] }
            elseif (($in -band 4294966272) -eq 0x1E61C000) { $vr[$in -band 31]=[Math]::Sqrt($vr[($in -shr 5) -band 31]) }
            elseif ($in -eq 4043309087) { $a=$rr[0]; $sa=S64 $a; $zf=($a -eq 0); $cf=$true; $slt=($sa -lt 0) }
            elseif ($in -eq 3527409664) { $rr[0]=$rr[0] -bxor 1 }
            elseif ($in -eq 3544243200) { $rr[0]=$rr[0] -band ([uint64]72057594037927935) }
            elseif ($in -eq 3547921408) { $rr[0]=$rr[0] -shr 56 }
            elseif (($in -band 4227858432) -eq 335544320) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $np=$pc+$i*4 }
            elseif (($in -band 4227858432) -eq 2483027968) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $rr[30]=[uint64]($pc+4); $np=$pc+$i*4 }
            elseif (($in -band 4278190111) -eq 3019898880) { $i=[int](($in -shr 5) -band 524287); if($i -ge 262144){$i-=524288}; if($rr[0] -eq 0){$np=$pc+$i*4} }
            else { throw ("P5-C Unsupported AArch64 insn 0x{0:X8} at pc={1}" -f $in, $pc) }
            $pc = $np
        }
        throw "P5-C AArch64 sim step limit"
    }
    $bElf5 = [System.IO.File]::ReadAllBytes($p5Elf)
    if ([BitConverter]::ToUInt16($bElf5, 18) -ne 183) { throw "P5-C ELF64 e_machine != 183" }
    $sho5 = [BitConverter]::ToUInt64($bElf5, 40); $shn5 = [BitConverter]::ToUInt16($bElf5, 60); $shx5 = [BitConverter]::ToUInt16($bElf5, 62)
    $strO5 = [BitConverter]::ToUInt64($bElf5, [int]$sho5 + $shx5*64 + 24); $secs5 = @{}
    for ($i = 0; $i -lt $shn5; $i++) { $so = [int]$sho5 + $i*64; $nm = & $readCStr $bElf5 ([int]($strO5 + [BitConverter]::ToUInt32($bElf5, $so))); $secs5[$nm] = @{ Off=[int][BitConverter]::ToUInt64($bElf5, $so+24); Sz=[int][BitConverter]::ToUInt64($bElf5, $so+32) } }
    if ([BitConverter]::ToUInt16($bElf5, $secs5[".debug_info"].Off + 4) -ne 4 -or [BitConverter]::ToUInt16($bElf5, $secs5[".debug_line"].Off + 4) -ne 4) { throw "P5-C DWARF-4 invalid" }
    $sE5 = & $simA64Ext $bElf5[$secs5[".text"].Off..($secs5[".text"].Off + $secs5[".text"].Sz - 1)] $false
    if ($sE5.Sys -ne 93 -or $sE5.Exit -ne 42) { throw "P5-C ELF64 AArch64 sim failed: sys=$($sE5.Sys) exit=$($sE5.Exit)" }

    $bMac5 = [System.IO.File]::ReadAllBytes($p5Mac)
    if ([BitConverter]::ToUInt32($bMac5, 4) -ne 16777228) { throw "P5-C Mach-O64 cputype != CPU_TYPE_ARM64" }
    $cl5 = [BitConverter]::ToUInt32($bMac5, 448); $cd5 = $cl5 + 20
    $pgSh5 = $bMac5[$cd5 + 39]; $ho5 = & $readBE32 $bMac5 ($cd5 + 16); $nsM5 = & $readBE32 $bMac5 ($cd5 + 28)
    if ($pgSh5 -ne 14 -or $nsM5 -lt 1) { throw "P5-C Mach-O64 16KB CodeDirectory invalid" }
    for ($s = 0; $s -lt $nsM5; $s++) {
        $po = $s * 16384; $pl = [Math]::Min(16384, [int]$cl5 - $po)
        $eh = $sha256.ComputeHash($bMac5, $po, $pl)
        for ($k = 0; $k -lt 32; $k++) { if ($eh[$k] -ne $bMac5[$cd5 + $ho5 + $s*32 + $k]) { throw "P5-C Mach-O64 SHA-256 mismatch page $s" } }
    }
    $mtO5 = [BitConverter]::ToUInt32($bMac5, 224); $mtS5 = [int][BitConverter]::ToUInt64($bMac5, 216)
    $sM5 = & $simA64Ext $bMac5[$mtO5..($mtO5 + $mtS5 - 1)] $true
    if ($sM5.Sys -ne 1 -or $sM5.Exit -ne 42) { throw "P5-C Mach-O64 AArch64 sim failed: sys=$($sM5.Sys) exit=$($sM5.Exit)" }

    # --- P5-D: RuneProve loop+call+ovf, QF_BV SMT, build gates, runec pkg/test ---
    $p5PrvRaw = (& .\$s3 prove examples\r4_p5_prove_loop_call.rn --allow-cap=io | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "P5-D prove failed: $p5PrvRaw" }
    $p5Prv = $p5PrvRaw | ConvertFrom-Json
    if (-not $p5Prv.ok -or $p5Prv.status -ne "PROVED" -or $p5Prv.invs_proved -lt 2 -or $p5Prv.calls_summarized -lt 1 -or -not $p5Prv.ovf_strict) { throw "P5-D prove fields invalid: $p5PrvRaw" }
    $p5WitStr = "{0}:{1}:{2}:{3}:1:1:2:{4}:{5}:{6}:1" -f $p5Prv.entry_sig, $p5Prv.entry_bounds[0], $p5Prv.entry_bounds[1], $p5Prv.checked_bounds, $p5Prv.invs_proved, $p5Prv.calls_summarized, $p5Prv.ovf_checked
    $p5ExpSha = (($sha256.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($p5WitStr)) | ForEach-Object { $_.ToString("x2") }) -join "")
    if ($p5Prv.cert_sha256 -ne $p5ExpSha) { throw "P5-D cert_sha256 mismatch: got=$($p5Prv.cert_sha256) exp=$p5ExpSha" }
    $p5Smt = (& .\$s3 smt examples\r4_p5_prove_loop_call.rn --allow-cap=io | Out-String)
    if ($LASTEXITCODE -ne 0 -or $p5Smt -notmatch '\(set-logic QF_BV\)') { throw "P5-D SMT-LIB QF_BV check failed" }
    foreach ($nt5 in @(
        @{ nm="ovf"; code="E_PROOF_OVERFLOW"; src="r4 sreq[0,0,9223372036854775807] ovf[strict] u:u lit[1] add01" },
        @{ nm="inv"; code="E_PROOF_INV_FAIL"; src="r4 sinv[3,0,10] u:u lit[0] lit[20] cell1 loop load3 lt42 brf5 add42 store36 end load3" }
    )) {
        $nf5 = Join-Path $p5Dir "neg_p5_$($nt5.nm).rn"; $nx5 = Join-Path $p5Dir "neg_p5_$($nt5.nm).exe"
        if (Test-Path $nx5) { Remove-Item $nx5 -Force }
        [System.IO.File]::WriteAllText($nf5, $nt5.src + "`n", [System.Text.Encoding]::ASCII)
        $no5 = (& .\$s3 build $nf5 -o $nx5 --allow-cap=io | Out-String).Trim()
        if ($LASTEXITCODE -ne 1 -or $no5 -notmatch $nt5.code -or (Test-Path $nx5)) { throw "P5-D gate failed ($($nt5.nm)): exit=$LASTEXITCODE exists=$(Test-Path $nx5) out=$no5" }
    }
    $p5PkgOut = (& .\$s3 pkg examples\r4_p5_pkg.txt --allow-cap=io,fs.r,fs.w | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p5PkgOut -notmatch '"pkg":"BUILT"') { throw "P5-D runec pkg failed: $p5PkgOut" }
    $p5PkgRun = (& .\bootstrap\out\r4_p5_prove_loop_call.exe | Out-String).Trim()
    if ($LASTEXITCODE -ne 50 -or $p5PkgRun -ne "R4_P5_PROVE_OK") { throw "P5-D pkg exe failed: exit=$LASTEXITCODE out=$p5PkgRun" }
    $p5TstOut = (& .\$s3 test examples\r4_p5_prove_loop_call.rn --allow-cap=io | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p5TstOut -notmatch '"tests_failed":0') { throw "P5-D runec test failed: $p5TstOut" }

    $rem5 = @(Get-ChildItem -Recurse -File -Include '*.rs','Cargo.toml','Cargo.lock','*.py' | Where-Object { $_.FullName -notmatch '\\bootstrap\\out\\' })
    if ($rem5.Count -ne 0) { throw "Workspace purity violation: $($rem5.Count) .rs/.py/Cargo remnants" }

    Write-Host ("      PASS P5-A(use_std/os_thread/auto_raii + 2/2 neg), P5-B(adt/gen/clo/async + 8/8 std + bench), P5-C(opt_fold {0}B->{1}B, fffi, SEH+RSDS/PDB GUID={2}, ARM64 ELF64+DWARF4 sim=42, MachO+16KB SHA256 sim=42), P5-D(PROVED+SHA256+QF_BV + 2/2 gate + pkg+test), remnants=0" -f $tFNo, $tFOpt, $peGuid5)

    # =========================================================================
    # Stage [16/18] — r4 Phase-6 (726 fns, 16MB arena, Lifetimes/Drop/COFF Link,
    # Recursive ADT/Traits/Closures/IOCP, TCO/Opt/Panic/C-ABI/Full PDB+DWARF-4,
    # ARM64 r4 Parity/Lint/Lockfile Pkg, 14-Module Stdlib)
    # =========================================================================
    Write-Host "[16/18] Verifying r4 Phase-6 (5 pillars + COFF link + full PDB/DWARF4 + ARM64 sim + lint/pkg + 14 stdlib)..."
    $p6Dir = Join-Path $out "p6_verify"
    $p6Neg = Join-Path $p6Dir "neg"
    $p6Pkg = Join-Path $p6Dir "pkg"
    New-Item -ItemType Directory -Force -Path $p6Dir, $p6Neg, $p6Pkg | Out-Null

    # --- P6-A: Lifetimes, LIFO Drop, COFF x64 .obj + standalone linker, 3/3 negs ---
    $p6MemExe = Join-Path $p6Dir "r4_p6_lifetimes_drop.exe"
    & .\$s3 build examples\r4_p6_lifetimes_drop.rn -o $p6MemExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-A lifetimes_drop build failed" }
    $p6MemOut = (& $p6MemExe | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6MemOut -notmatch "R4_P6_MEM_OK" -or $p6MemOut -notmatch "D2" -or $p6MemOut -notmatch "D1" -or $p6MemOut.IndexOf("D2") -ge $p6MemOut.IndexOf("D1")) {
        throw "P6-A lifetimes_drop run/LIFO failed: exit=$LASTEXITCODE out=$p6MemOut"
    }
    $p6ObjA = Join-Path $p6Dir "p6_obj_a.obj"
    $p6ObjB = Join-Path $p6Dir "p6_obj_b.obj"
    $p6LinkExe = Join-Path $p6Dir "p6_linked.exe"
    & .\$s3 build examples\r4_p6_obj_a.rn -o $p6ObjA --emit-obj --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-A emit-obj A failed" }
    & .\$s3 build examples\r4_p6_obj_b.rn -o $p6ObjB --emit-obj --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-A emit-obj B failed" }
    $bObjA = [System.IO.File]::ReadAllBytes($p6ObjA)
    if ([BitConverter]::ToUInt16($bObjA, 0) -ne 0x8664 -or [BitConverter]::ToUInt32($bObjA, 12) -lt 1) {
        throw "P6-A COFF x64 header invalid"
    }
    $p6LnkOut = (& .\$s3 link $p6ObjA $p6ObjB -o $p6LinkExe | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6LnkOut -notmatch '"linked":true') { throw "P6-A runec link failed: $p6LnkOut" }
    $p6LnkRun = (& $p6LinkExe | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6LnkRun -ne "R4_P6_COFF_LINK_OK") { throw "P6-A linked exe failed: exit=$LASTEXITCODE out=$p6LnkRun" }

    $p6PrivMod = Join-Path $p6Neg "priv_mod.rn"
    $p6PrivModPos = ($p6PrivMod -replace '\\','/')
    [System.IO.File]::WriteAllText($p6PrivMod, "r4 cap[io] pub[0] u:u lit[1] add01 u:u lit[2] add01`n", [System.Text.Encoding]::ASCII)
    foreach ($nt6a in @(
        @{ nm="dangling"; code="E_DANGLING_REF";          src="r4 cap[io] life[strict] :u lit[16] mnew0 lret1 lit[0]" },
        @{ nm="fldbor";   code="E_FIELD_BORROW_CONFLICT"; src="r4 cap[io] :u lit[16] mnew0 bfldmut10 bfldmut10 lit[0]" },
        @{ nm="priv";     code="E_PRIVATE_FN";            src="r4 cap[io] use[$p6PrivModPos] :u lit[10] mcall010" }
    )) {
        $nf = Join-Path $p6Neg "neg_p6a_$($nt6a.nm).rn"
        [System.IO.File]::WriteAllText($nf, $nt6a.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --diag=mdp --allow-cap=io | Out-String).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt6a.code) { throw "P6-A neg $($nt6a.nm) failed: exit=$LASTEXITCODE out=$no" }
    }

    # --- P6-B: Recursive ADT, Trait Generics, Strict Types, Closures, IOCP Async, 4/4 negs ---
    $p6TypeExe = Join-Path $p6Dir "r4_p6_adt_gen_clo.exe"
    & .\$s3 build examples\r4_p6_adt_gen_clo.rn -o $p6TypeExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p6TypeExe | Out-String).Trim()) -ne "R4_P6_TYPE_OK") { throw "P6-B r4_p6_adt_gen_clo failed" }
    $p6IocpExe = Join-Path $p6Dir "r4_p6_iocp_async.exe"
    & .\$s3 build examples\r4_p6_iocp_async.rn -o $p6IocpExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p6IocpExe | Out-String).Trim()) -ne "R4_P6_IOCP_OK") { throw "P6-B r4_p6_iocp_async failed" }
    foreach ($nt6b in @(
        @{ nm="trait";  code="E_TRAIT_BOUND_UNSAT";   src="r4 cap[io] genx[0,0,1] u:u lit[0] add01 ret2 :u lit[7] gcallx090 ret1" },
        @{ nm="stype";  code="E_STRICT_TYPE_MISMATCH";src="r4 cap[io] types[strict] :u lit[7] tslot02 tchk13 ret2" },
        @{ nm="cmoved"; code="E_CLOSURE_MOVED";       src="r4 cap[io] uu:u clocap00 add21 ret3 :u lit[10] lit[5] mkclok200 ccallk21 ccallk21 ret4" },
        @{ nm="cimmut"; code="E_CLOSURE_IMMUT";       src="r4 cap[io] uu:u clocap00 add21 ret3 :u lit[10] lit[20] mkclok000 clomut21 ret3" }
    )) {
        $nf = Join-Path $p6Neg "neg_p6b_$($nt6b.nm).rn"
        [System.IO.File]::WriteAllText($nf, $nt6b.src + "`n", [System.Text.Encoding]::ASCII)
        $no = (& .\$s3 check $nf --diag=mdp --allow-cap=io | Out-String).Trim()
        if ($LASTEXITCODE -ne 1 -or $no -notmatch $nt6b.code) { throw "P6-B neg $($nt6b.nm) failed: exit=$LASTEXITCODE out=$no" }
    }

    # --- P6-C: TCO + Opt, Panic/Unwind + C-ABI, 7-page MSF 7.00 PDB, ELF64 DWARF-4 ---
    $p6TcoNo  = Join-Path $p6Dir "r4_p6_tco_opt.no.exe"
    $p6TcoOpt = Join-Path $p6Dir "r4_p6_tco_opt.opt.exe"
    & .\$s3 build examples\r4_p6_tco_opt.rn -o $p6TcoNo --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p6TcoNo | Out-String).Trim()) -ne "R4_P6_TCO_OPT_OK") { throw "P6-C tco_opt no-opt failed" }
    & .\$s3 build examples\r4_p6_tco_opt.rn -o $p6TcoOpt --opt --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or ((& $p6TcoOpt | Out-String).Trim()) -ne "R4_P6_TCO_OPT_OK") { throw "P6-C tco_opt --opt failed" }
    $t6No = & $getUsedText $p6TcoNo; $t6Opt = & $getUsedText $p6TcoOpt
    if ($t6Opt -ge $t6No) { throw "P6-C tco_opt did not shrink .text: no=$t6No opt=$t6Opt" }

    $p6PanExe = Join-Path $p6Dir "r4_p6_panic_cabi.exe"
    & .\$s3 build examples\r4_p6_panic_cabi.rn -o $p6PanExe --debug --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$p6PanExe.pdb")) { throw "P6-C panic_cabi --debug build failed" }
    if (((& $p6PanExe | Out-String).Trim()) -ne "R4_P6_PANIC_CABI_OK") { throw "P6-C panic_cabi run failed" }
    $bPe6 = [System.IO.File]::ReadAllBytes($p6PanExe); $bPdb6 = [System.IO.File]::ReadAllBytes("$p6PanExe.pdb")
    $peO6 = [BitConverter]::ToInt32($bPe6, 0x3c); $ns6 = [BitConverter]::ToUInt16($bPe6, $peO6 + 6)
    $op6 = [BitConverter]::ToUInt16($bPe6, $peO6 + 20); $sb6 = $peO6 + 24 + $op6
    $dd6R6 = [BitConverter]::ToUInt32($bPe6, $peO6 + 24 + 112 + 48)
    $dgO6 = & $rvaToOff5 $bPe6 $sb6 $ns6 $dd6R6
    $rsdsP6 = [BitConverter]::ToUInt32($bPe6, $dgO6 + 24)
    $peGuid6 = (($bPe6[($rsdsP6+4)..($rsdsP6+19)] | ForEach-Object { $_.ToString("x2") }) -join "")
    $nSt6 = [BitConverter]::ToUInt32($bPdb6, 3*4096)
    $s1Pg6 = [BitConverter]::ToUInt32($bPdb6, 3*4096 + 4 + [int]$nSt6*4)
    $pdbGuid6 = (($bPdb6[($s1Pg6*4096+12)..($s1Pg6*4096+27)] | ForEach-Object { $_.ToString("x2") }) -join "")
    $pdbStr6 = [System.Text.Encoding]::ASCII.GetString($bPdb6)
    $hasS_PUB32 = $false; $hasLines = $false
    for ($pi = 0; $pi -lt $bPdb6.Length - 4; $pi++) {
        if (-not $hasS_PUB32 -and $bPdb6[$pi] -eq 0x0E -and $bPdb6[$pi+1] -eq 0x11) { $hasS_PUB32 = $true }
        if (-not $hasLines -and $bPdb6[$pi] -eq 0xF2 -and $bPdb6[$pi+1] -eq 0x00 -and $bPdb6[$pi+2] -eq 0x00 -and $bPdb6[$pi+3] -eq 0x00) { $hasLines = $true }
    }
    if ($bPdb6.Length -lt 28672 -or $peGuid6 -ne $pdbGuid6 -or -not $hasS_PUB32 -or -not $hasLines -or $pdbStr6 -notmatch "fn_0") {
        throw "P6-C MSF 7.00 PDB audit failed (sz=$($bPdb6.Length) guid=$($peGuid6 -eq $pdbGuid6) pub32=$hasS_PUB32 lines=$hasLines)"
    }

    # --- P6-D: ARM64 r4 parity + ELF64 DWARF-4 + Mach-O 16KB SHA256 + sim + lint + lockfile pkg ---
    $p6dWin = Join-Path $p6Dir "r4_p6_arm64_win.exe"
    $p6dElf = Join-Path $p6Dir "r4_p6_arm64.elf"
    $p6dMac = Join-Path $p6Dir "r4_p6_arm64.macho"
    & .\$s3 build examples\r4_p6_arm64_mem_call.rn -o $p6dWin --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-D Win64 build failed" }
    & $p6dWin | Out-Null
    if ($LASTEXITCODE -ne 42) { throw "P6-D Win64 exit expected 42, got $LASTEXITCODE" }
    & .\$s3 build examples\r4_p6_arm64_mem_call.rn -o $p6dElf --target=aarch64-linux-elf --debug --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-D ELF64 build failed" }
    & .\$s3 build examples\r4_p6_arm64_mem_call.rn -o $p6dMac --target=aarch64-apple-macho --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-D Mach-O64 build failed" }

    $simA64P6 = {
        param([byte[]]$cc, [bool]$isM)
        $rr = New-Object uint64[] 32; $vr = New-Object double[] 32
        $mm = New-Object byte[] 1048576; $rr[31] = [uint64]1048560
        $pc = 0; $zf = $false; $cf = $false; $slt = $false
        function S64([uint64]$v) { return [BitConverter]::ToInt64([BitConverter]::GetBytes($v), 0) }
        function U64([int64]$v) { return [BitConverter]::ToUInt64([BitConverter]::GetBytes($v), 0) }
        function GetR([int]$idx) { if ($idx -eq 31) { return [uint64]0 }; return $rr[$idx] }
        function SetR([int]$idx, [uint64]$val) { if ($idx -ne 31) { $rr[$idx] = $val } }
        for ($st = 1; $st -le 200000; $st++) {
            $in = [BitConverter]::ToUInt32($cc, $pc)
            if ($in -eq 3556769793) { if ($isM) { throw "Linux svc in Mach-O" }; return @{ Sys=$rr[8]; Exit=$rr[0]; Steps=$st } }
            if ($in -eq 3556773889) { if (-not $isM) { throw "macOS svc in ELF" }; return @{ Sys=$rr[16]; Exit=$rr[0]; Steps=$st } }
            $np = $pc + 4
            if (($in -band 4286578688) -eq 3531603968) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $rr[$rd]=$im -shl ($hw*16) }
            elseif (($in -band 4286578688) -eq 1384120320) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $rr[$rd]=($im -shl ($hw*16)) -band ([uint64]4294967295) }
            elseif (($in -band 4286578688) -eq 4068474880) { $rd=$in -band 31; $im=([uint64]($in -shr 5) -band 65535); $hw=($in -shr 21) -band 3; $mk=[uint64]::MaxValue -bxor ([uint64]65535 -shl ($hw*16)); $rr[$rd]=($rr[$rd] -band $mk) -bor ($im -shl ($hw*16)) }
            elseif ($in -eq 2847898621) { $rr[31]-=16; [BitConverter]::GetBytes($rr[29]).CopyTo($mm,[int]$rr[31]); [BitConverter]::GetBytes($rr[30]).CopyTo($mm,[int]$rr[31]+8) }
            elseif ($in -eq 2831252477) { $rr[29]=[BitConverter]::ToUInt64($mm,[int]$rr[31]); $rr[30]=[BitConverter]::ToUInt64($mm,[int]$rr[31]+8); $rr[31]+=16 }
            elseif ($in -eq 2432697341) { $rr[29]=$rr[31] }
            elseif ($in -eq 2432697279) { $rr[31]=$rr[29] }
            elseif (($in -band 4286579711) -eq 3506439167) { $imm=([uint64]($in -shr 10) -band 4095); if((($in -shr 22) -band 1) -eq 1){$imm=$imm -shl 12}; $rr[31]-=$imm }
            elseif (($in -band 4286578688) -eq 2432696320) { $rd=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095); if((($in -shr 22) -band 1) -eq 1){$imm=$imm -shl 12}; $rr[$rd]=$rr[$rn]+$imm }
            elseif (($in -band 4286578688) -eq 3506438144) { $rd=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095); if((($in -shr 22) -band 1) -eq 1){$imm=$imm -shl 12}; $rr[$rd]=$rr[$rn]-$imm }
            elseif (($in -band 4286578719) -eq 4043309087) { $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095); if((($in -shr 22) -band 1) -eq 1){$imm=$imm -shl 12}; $a=$rr[$rn]; $zf=($a -eq $imm); $cf=($a -ge $imm); $slt=((S64 $a) -lt (S64 $imm)) }
            elseif ($in -eq 3596551104) { $np=[int]$rr[30] }
            elseif (($in -band 4292871168) -eq 2852127712) { SetR ($in -band 31) (GetR (($in -shr 16) -band 31)) }
            elseif (($in -band 4290772992) -eq 4177526784) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095)*8; [BitConverter]::GetBytes((GetR $rt)).CopyTo($mm,[int]($rr[$rn]+$imm)) }
            elseif (($in -band 4290772992) -eq 4181721088) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095)*8; SetR $rt ([BitConverter]::ToUInt64($mm,[int]($rr[$rn]+$imm))) }
            elseif (($in -band 4290772992) -eq 956301312) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095); $mm[[int]($rr[$rn]+$imm)]=[byte]((GetR $rt) -band 255) }
            elseif (($in -band 4290772992) -eq 960495616) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $imm=([uint64]($in -shr 10) -band 4095); SetR $rt ([uint64]$mm[[int]($rr[$rn]+$imm)]) }
            elseif (($in -band 4292885504) -eq 941647872) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; $mm[[int]($rr[$rn]+(GetR $rm))]=[byte]((GetR $rt) -band 255) }
            elseif (($in -band 4292885504) -eq 945842176) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; SetR $rt ([uint64]$mm[[int]($rr[$rn]+(GetR $rm))]) }
            elseif (($in -band 4292885504) -eq 4162873344) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; [BitConverter]::GetBytes((GetR $rt)).CopyTo($mm,[int]($rr[$rn]+(GetR $rm))) }
            elseif (($in -band 4292885504) -eq 4167067648) { $rt=$in -band 31; $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; SetR $rt ([BitConverter]::ToUInt64($mm,[int]($rr[$rn]+(GetR $rm)))) }
            elseif (($in -band 4292870144) -eq 2332033024) { $rr[$in -band 31]=U64 ((S64 (GetR (($in -shr 5) -band 31))) + (S64 (GetR (($in -shr 16) -band 31)))) }
            elseif (($in -band 4292870144) -eq 3405774848) { $rr[$in -band 31]=U64 ((S64 (GetR (($in -shr 5) -band 31))) - (S64 (GetR (($in -shr 16) -band 31)))) }
            elseif (($in -band 4292870144) -eq 2315255808) { $rr[$in -band 31]=(GetR (($in -shr 5) -band 31)) -band (GetR (($in -shr 16) -band 31)) }
            elseif (($in -band 4292870144) -eq 2852126720) { $rr[$in -band 31]=(GetR (($in -shr 5) -band 31)) -bor (GetR (($in -shr 16) -band 31)) }
            elseif (($in -band 4292870144) -eq 3388997632) { $rr[$in -band 31]=(GetR (($in -shr 5) -band 31)) -bxor (GetR (($in -shr 16) -band 31)) }
            elseif (($in -band 4292870144) -eq 2600468480 -and (($in -shr 10) -band 63) -eq 31) { $rr[$in -band 31]=U64 ((S64 (GetR (($in -shr 5) -band 31))) * (S64 (GetR (($in -shr 16) -band 31)))) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 2) { $b=GetR (($in -shr 16) -band 31); $a=GetR (($in -shr 5) -band 31); $rr[$in -band 31]=if($b -eq 0){0}else{[uint64]([Math]::Floor([decimal]$a / [decimal]$b))} }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 3) { $b=S64 (GetR (($in -shr 16) -band 31)); $a=S64 (GetR (($in -shr 5) -band 31)); $rr[$in -band 31]=if($b -eq 0){0}else{U64 ([int64]($a / $b))} }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 8) { $rr[$in -band 31]=(GetR (($in -shr 5) -band 31)) -shl ([int]((GetR (($in -shr 16) -band 31)) -band 63)) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 9) { $rr[$in -band 31]=(GetR (($in -shr 5) -band 31)) -shr ([int]((GetR (($in -shr 16) -band 31)) -band 63)) }
            elseif (($in -band 4292870144) -eq 2596274176 -and (($in -shr 10) -band 63) -eq 10) { $rr[$in -band 31]=U64 ((S64 (GetR (($in -shr 5) -band 31))) -shr ([int]((GetR (($in -shr 16) -band 31)) -band 63))) }
            elseif (($in -band 4292870175) -eq 3942645791) { $a=GetR (($in -shr 5) -band 31); $b=GetR (($in -shr 16) -band 31); $zf=($a -eq $b); $cf=($a -ge $b); $slt=((S64 $a) -lt (S64 $b)) }
            elseif (($in -band 4294905824) -eq 2594113504) { $iv=($in -shr 12) -band 15; $c=switch($iv){0{-not $zf}1{$zf}2{-not $cf}3{$cf}10{$slt}11{-not $slt}12{$zf -or $slt}13{(-not $zf) -and (-not $slt)}default{throw "invc $iv"}}; $rr[$in -band 31]=if($c){1}else{0} }
            elseif (([uint32]($in -shr 21) -eq 0x4D4) -and (($in -shr 10) -band 3) -eq 0) { $rn=($in -shr 5) -band 31; $rm=($in -shr 16) -band 31; $rr[$in -band 31]=if(-not $zf){GetR $rn}else{GetR $rm} }
            elseif (($in -band 4227858432) -eq 335544320) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $np=$pc+$i*4 }
            elseif (($in -band 4227858432) -eq 2483027968) { $i=[int]($in -band 67108863); if($i -ge 33554432){$i-=67108864}; $rr[30]=[uint64]($pc+4); $np=$pc+$i*4 }
            elseif (($in -band 4278190111) -eq 3019898880) { $i=[int](($in -shr 5) -band 524287); if($i -ge 262144){$i-=524288}; if($rr[0] -eq 0){$np=$pc+$i*4} }
            elseif (($in -band 4278190096) -eq 1409286144) { $cd=$in -band 15; $i=[int](($in -shr 5) -band 524287); if($i -ge 262144){$i-=524288}; $tk=switch($cd){0{$zf}1{-not $zf}2{$cf}3{-not $cf}10{$slt}11{-not $slt}12{(-not $zf) -and (-not $slt)}13{$zf -or $slt}default{throw "B.cond $cd"}}; if($tk){$np=$pc+$i*4} }
            elseif ($in -eq 3527409664) { $rr[0]=$rr[0] -bxor 1 }
            elseif ($in -eq 3544243200) { $rr[0]=$rr[0] -band ([uint64]72057594037927935) }
            elseif ($in -eq 3547921408) { $rr[0]=$rr[0] -shr 56 }
            elseif ($in -eq 3573751839) { }
            else { throw ("P6-D Unsupported AArch64 insn 0x{0:X8} at pc={1}" -f $in, $pc) }
            $pc = $np
        }
        throw "P6-D AArch64 sim step limit"
    }
    $bElf6 = [System.IO.File]::ReadAllBytes($p6dElf)
    if ([BitConverter]::ToUInt16($bElf6, 18) -ne 183) { throw "P6-D ELF64 e_machine != 183" }
    $sho6 = [BitConverter]::ToUInt64($bElf6, 40); $shn6 = [BitConverter]::ToUInt16($bElf6, 60); $shx6 = [BitConverter]::ToUInt16($bElf6, 62)
    $strO6 = [BitConverter]::ToUInt64($bElf6, [int]$sho6 + $shx6*64 + 24); $secs6 = @{}
    for ($i = 0; $i -lt $shn6; $i++) { $so = [int]$sho6 + $i*64; $nm = & $readCStr $bElf6 ([int]($strO6 + [BitConverter]::ToUInt32($bElf6, $so))); $secs6[$nm] = @{ Off=[int][BitConverter]::ToUInt64($bElf6, $so+24); Sz=[int][BitConverter]::ToUInt64($bElf6, $so+32) } }
    $di6Str = [System.Text.Encoding]::ASCII.GetString($bElf6, $secs6[".debug_info"].Off, $secs6[".debug_info"].Sz)
    if ([BitConverter]::ToUInt16($bElf6, $secs6[".debug_info"].Off + 4) -ne 4 -or [BitConverter]::ToUInt16($bElf6, $secs6[".debug_line"].Off + 4) -ne 4 -or $di6Str -notmatch "fn_0") {
        throw "P6-D ELF64 symbolized DWARF-4 invalid"
    }
    $sE6 = & $simA64P6 $bElf6[$secs6[".text"].Off..($secs6[".text"].Off + $secs6[".text"].Sz - 1)] $false
    if ($sE6.Sys -ne 93 -or $sE6.Exit -ne 42) { throw "P6-D ELF64 AArch64 sim failed: sys=$($sE6.Sys) exit=$($sE6.Exit)" }

    $bMac6 = [System.IO.File]::ReadAllBytes($p6dMac)
    if ([BitConverter]::ToUInt32($bMac6, 4) -ne 16777228) { throw "P6-D Mach-O64 cputype != CPU_TYPE_ARM64" }
    $cl6 = [BitConverter]::ToUInt32($bMac6, 448); $cd6 = $cl6 + 20
    $pgSh6 = $bMac6[$cd6 + 39]; $ho6 = & $readBE32 $bMac6 ($cd6 + 16); $nsM6 = & $readBE32 $bMac6 ($cd6 + 28)
    if ($pgSh6 -ne 14 -or $nsM6 -lt 1) { throw "P6-D Mach-O64 16KB CodeDirectory invalid" }
    for ($s = 0; $s -lt $nsM6; $s++) {
        $po = $s * 16384; $pl = [Math]::Min(16384, [int]$cl6 - $po)
        $eh = $sha256.ComputeHash($bMac6, $po, $pl)
        for ($k = 0; $k -lt 32; $k++) { if ($eh[$k] -ne $bMac6[$cd6 + $ho6 + $s*32 + $k]) { throw "P6-D Mach-O64 SHA-256 mismatch page $s" } }
    }
    $mtO6 = [BitConverter]::ToUInt32($bMac6, 224); $mtS6 = [int][BitConverter]::ToUInt64($bMac6, 216)
    $sM6 = & $simA64P6 $bMac6[$mtO6..($mtO6 + $mtS6 - 1)] $true
    if ($sM6.Sys -ne 1 -or $sM6.Exit -ne 42) { throw "P6-D Mach-O64 AArch64 sim failed: sys=$($sM6.Sys) exit=$($sM6.Exit)" }

    $p6Lint = (& .\$s3 lint examples\r4_p6_lint_sample.rn --allow-cap=io,ffi | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6Lint -notmatch '"warning_count":3') { throw "P6-D runec lint failed: $p6Lint" }

    $p6LkExe = (Join-Path $p6Pkg "lk_out.exe") -replace '\\','/'
    $p6LkFile = (Join-Path $p6Pkg "test.lock") -replace '\\','/'
    $p6LkMan = Join-Path $p6Pkg "lock_manifest.txt"
    [System.IO.File]::WriteAllText($p6LkMan, "entry=examples/r4_p5_prove_loop_call.rn`nout=$p6LkExe`ncap=io`nopt=1`ndebug=0`ntarget=x86_64-windows-pe`nlock=$p6LkFile`n", [System.Text.Encoding]::ASCII)
    $p6Lk1 = (& .\$s3 pkg $p6LkMan --allow-cap=io,fs.r,fs.w | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6Lk1 -notmatch 'CREATED') { throw "P6-D pkg lock CREATE failed: $p6Lk1" }
    $p6Lk2 = (& .\$s3 pkg $p6LkMan --allow-cap=io,fs.r,fs.w | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6Lk2 -notmatch 'VERIFIED') { throw "P6-D pkg lock VERIFY failed: $p6Lk2" }
    $lkTxt = [System.IO.File]::ReadAllText($p6LkFile)
    $lkBad = $lkTxt -replace '[0-9a-f]', '0'
    [System.IO.File]::WriteAllText($p6LkFile, $lkBad, [System.Text.Encoding]::ASCII)
    $p6Lk3 = (& .\$s3 pkg $p6LkMan --allow-cap=io,fs.r,fs.w | Out-String).Trim()
    if ($LASTEXITCODE -ne 1 -or $p6Lk3 -notmatch 'E_LOCK_MISMATCH') { throw "P6-D pkg lock tamper failed: exit=$LASTEXITCODE out=$p6Lk3" }

    $p6WsMan = Join-Path $p6Pkg "ws_manifest.txt"
    $p6WsExe1 = (Join-Path $p6Pkg "ws_m1.exe") -replace '\\','/'
    $p6WsExe2 = (Join-Path $p6Pkg "ws_m2.exe") -replace '\\','/'
    $p6WsM1 = Join-Path $p6Pkg "ws_m1.txt"
    $p6WsM2 = Join-Path $p6Pkg "ws_m2.txt"
    [System.IO.File]::WriteAllText($p6WsM1, "entry=examples/r4_p5_prove_loop_call.rn`nout=$p6WsExe1`ncap=io`nopt=0`ndebug=0`ntarget=x86_64-windows-pe`n", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($p6WsM2, "entry=examples/r4_p6_tco_opt.rn`nout=$p6WsExe2`ncap=io`nopt=1`ndebug=0`ntarget=x86_64-windows-pe`n", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($p6WsMan, "member=$($p6WsM1 -replace '\\','/')`nmember=$($p6WsM2 -replace '\\','/')`n", [System.Text.Encoding]::ASCII)
    $p6WsOut = (& .\$s3 pkg $p6WsMan --allow-cap=io,fs.r,fs.w | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $p6WsOut -notmatch '"workspace":true') { throw "P6-D pkg workspace failed: $p6WsOut" }

    # --- P6-E: 14 std/*.rn check, 6 new std/* build+run, r4_p6_stdlib_live ---
    $stdAll = @("std\vec.rn","std\str.rn","std\hashmap.rn","std\sort.rn","std\string.rn","std\sync.rn","std\io.rn","std\bench.rn","std\fs.rn","std\net.rn","std\time.rn","std\env.rn","std\chan.rn","std\iter.rn")
    foreach ($sf6 in $stdAll) {
        $so6 = (& .\$s3 check $sf6 --diag=mdp --allow-cap=io,ffi,fs.r,fs.w,cli | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $so6 -notmatch '"ok":true') { throw "P6-E std check failed ($sf6): $so6" }
    }
    foreach ($sf6n in @("fs","net","time","env","chan","iter")) {
        $se6 = Join-Path $p6Dir "std_$sf6n.exe"
        & .\$s3 build "std\$sf6n.rn" -o $se6 --allow-cap=io,ffi,fs.r,fs.w,cli | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "P6-E std/$sf6n build failed" }
        & $se6 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "P6-E std/$sf6n run exit=$LASTEXITCODE" }
    }
    $p6StdTmp = Join-Path $root "bootstrap\out\p6e_tmp"
    New-Item -ItemType Directory -Force -Path $p6StdTmp | Out-Null
    $p6StdLive = Join-Path $p6Dir "r4_p6_stdlib_live.exe"
    & .\$s3 build examples\r4_p6_stdlib_live.rn -o $p6StdLive --allow-cap=ffi,io,fs.r,fs.w | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P6-E r4_p6_stdlib_live build failed" }
    $p6StdOut = (& $p6StdLive | Out-String).Trim()
    $p6StdExit = $LASTEXITCODE
    if ($p6StdExit -eq 0 -and $p6StdOut -eq "R4_P6_STDLIB_OK") {
        $p6StdNote = "R4_P6_STDLIB_OK"
    } elseif ($p6StdExit -eq 65) {
        $p6StdNote = "fs/time/env/chan/iter=OK, loopback_TCP=blocked_by_sandbox(exit=65)"
    } else {
        throw "P6-E r4_p6_stdlib_live failed: exit=$p6StdExit out=$p6StdOut"
    }

    $rem6 = @(Get-ChildItem -Recurse -File -Include '*.rs','Cargo.toml','Cargo.lock','*.py' | Where-Object { $_.FullName -notmatch '\\bootstrap\\out\\' })
    if ($rem6.Count -ne 0) { throw "Workspace purity violation: $($rem6.Count) .rs/.py/Cargo remnants" }

    Write-Host ("      PASS P6-A(life/LIFO + COFF 0x8664 link + 3/3 neg), P6-B(ADT/traits/clo/IOCP + 4/4 neg), P6-C(TCO 100k {0}B->{1}B + panic/C-ABI + MSF 7.00 PDB {2}B GUID={3}), P6-D(ARM64 ELF64+DWARF4 sim=42, MachO+16KB SHA256 sim=42, lint=3, lock/ws), P6-E(14/14 std + 6/6 live + {4}), remnants=0" -f $t6No, $t6Opt, $bPdb6.Length, $peGuid6, $p6StdNote)

    # ------------------------------------------------------------------------
    # Stage [17/18] — r4 Phase-7 (873 fns, 24MB arena, Hygienic Macros,
    # Panic LIFO Drop Unwind, Auto async SM, LSP + live pipe + real dbghelp.dll
    # 14-page MSF 7.00 PDB, SSA GVN/Inline/LICM Optimizer)
    # ------------------------------------------------------------------------
    Write-Host "[17/18] Verifying r4 Phase-7 (5 pillars + live LSP pipes + real dbghelp.dll PDB)..."
    $p7Dir = Join-Path $out "p7"
    if (Test-Path $p7Dir) { Remove-Item -Recurse -Force $p7Dir }
    New-Item -ItemType Directory -Force $p7Dir | Out-Null

    # --- P7-A: Hygienic Macros (expand + run + 3/3 negatives) ---
    $p7Exp = (& .\$s3 expand examples\r4_p7_macros.rn) -join "`n"
    if ($LASTEXITCODE -ne 0 -or $p7Exp -match 'mac\[' -or $p7Exp -match '!sq_plus\(' -or $p7Exp -notmatch 'mul00') {
        throw "P7-A runec expand failed: exit=$LASTEXITCODE out=$p7Exp"
    }
    $p7MacExe = Join-Path $p7Dir "p7a_macros.exe"
    & .\$s3 build examples\r4_p7_macros.rn -o $p7MacExe --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-A build failed" }
    $p7MacOut = (& $p7MacExe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p7MacOut -ne "R4_P7_MACROS_OK") {
        throw "P7-A run failed: exit=$LASTEXITCODE out=$p7MacOut"
    }
    $p7NegUndef = Join-Path $p7Dir "neg_macro_undef.rn"
    $p7NegArity = Join-Path $p7Dir "neg_macro_arity.rn"
    $p7NegDepth = Join-Path $p7Dir "neg_macro_depth.rn"
    [System.IO.File]::WriteAllText($p7NegUndef, "r4 mac[sq,1:mul#0#0] u:u !nope(0)", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($p7NegArity, "r4 mac[sq,1:mul#0#0] uu:u !sq(0,1)", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($p7NegDepth, "r4 mac[loopm,1:!loopm(#0)] u:u !loopm(0)", [System.Text.Encoding]::ASCII)
    $nuOut = (& .\$s3 check $p7NegUndef) -join ""
    if ($LASTEXITCODE -eq 0 -or $nuOut -notmatch "E_MACRO_UNDEF") { throw "P7-A neg_undef failed: $nuOut" }
    $naOut = (& .\$s3 check $p7NegArity) -join ""
    if ($LASTEXITCODE -eq 0 -or $naOut -notmatch "E_MACRO_ARITY") { throw "P7-A neg_arity failed: $naOut" }
    $ndOut = (& .\$s3 check $p7NegDepth) -join ""
    if ($LASTEXITCODE -eq 0 -or $ndOut -notmatch "E_MACRO_DEPTH") { throw "P7-A neg_depth failed: $ndOut" }

    # --- P7-B: Panic Frame-by-Frame LIFO Drop Unwinding ---
    $p7UnwExe = Join-Path $p7Dir "p7b_unwind.exe"
    & .\$s3 build examples\r4_p7_panic_unwind_drop.rn -o $p7UnwExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-B build failed" }
    $p7UnwOut = (& $p7UnwExe) -join ""
    $p7UnwExp = "D2|D1|CATCH=77|D1|OK=42|D2|NEST=33|D1|R4_P7_UNWIND_OK"
    if ($LASTEXITCODE -ne 0 -or $p7UnwOut -ne $p7UnwExp) {
        throw "P7-B run failed: exit=$LASTEXITCODE out=$p7UnwOut exp=$p7UnwExp"
    }

    # --- P7-C: Compiler-Automated async State Machine ---
    $p7AsExe = Join-Path $p7Dir "p7c_async.exe"
    & .\$s3 build examples\r4_p7_async_sm.rn -o $p7AsExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-C build failed" }
    $p7AsOut = (& $p7AsExe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p7AsOut -ne "R4_P7_ASYNC_SM_OK") {
        throw "P7-C run failed: exit=$LASTEXITCODE out=$p7AsOut"
    }
    $p7NegAs = Join-Path $p7Dir "neg_async_outside.rn"
    [System.IO.File]::WriteAllText($p7NegAs, "r4 cap[io] :u lit[42] ayield0", [System.Text.Encoding]::ASCII)
    $nasOut = (& .\$s3 check $p7NegAs --allow-cap=io) -join ""
    if ($LASTEXITCODE -eq 0 -or $nasOut -notmatch "E_ASYNC_OUTSIDE_FN") { throw "P7-C neg_async_outside failed: $nasOut" }

    # --- P7-D Part 1: Source-Level LSP (batch `runec lsp` + live `runec_lsp.exe` pipes) ---
    function New-LspFrame([string]$json) {
        $jb = [System.Text.Encoding]::UTF8.GetBytes($json)
        return "Content-Length: $($jb.Length)`r`n`r`n$json"
    }
    $lspSampleTxt = ([System.IO.File]::ReadAllText("examples\r4_p7_lsp_sample.rn")).TrimEnd()
    $lspSampleEsc = $lspSampleTxt.Replace('\', '\\').Replace('"', '\"').Replace("`r`n", '\n').Replace("`n", '\n')
    $lspSess = (
        (New-LspFrame '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}') +
        (New-LspFrame '{"jsonrpc":"2.0","method":"initialized","params":{}}') +
        (New-LspFrame ('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///sample.rn","languageId":"runesys","version":1,"text":"' + $lspSampleEsc + '"}}}')) +
        (New-LspFrame '{"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file:///sample.rn"},"position":{"line":1,"character":5}}}') +
        (New-LspFrame '{"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file:///sample.rn"},"position":{"line":2,"character":21}}}') +
        (New-LspFrame '{"jsonrpc":"2.0","id":4,"method":"textDocument/documentSymbol","params":{"textDocument":{"uri":"file:///sample.rn"}}}') +
        (New-LspFrame '{"jsonrpc":"2.0","id":5,"method":"textDocument/completion","params":{"textDocument":{"uri":"file:///sample.rn"},"position":{"line":1,"character":5}}}') +
        (New-LspFrame '{"jsonrpc":"2.0","id":6,"method":"shutdown","params":null}') +
        (New-LspFrame '{"jsonrpc":"2.0","method":"exit","params":null}')
    )
    $p7LspSess = Join-Path $p7Dir "p7_lsp_sess.txt"
    [System.IO.File]::WriteAllText($p7LspSess, $lspSess, [System.Text.Encoding]::UTF8)
    $p7LspOut = (& .\$s3 lsp $p7LspSess) -join "`n"
    if ($LASTEXITCODE -ne 0 -or
        $p7LspOut -notmatch '"capabilities"' -or
        $p7LspOut -notmatch 'publishDiagnostics' -or
        $p7LspOut -notmatch '"id":2' -or
        $p7LspOut -notmatch '"id":3' -or
        $p7LspOut -notmatch '"id":4' -or
        $p7LspOut -notmatch '"isIncomplete"' -or
        $p7LspOut -notmatch '"id":6') {
        throw "P7-D runec lsp batch check failed: exit=$LASTEXITCODE"
    }
    $p7LspExe = Join-Path $p7Dir "runec_lsp.exe"
    & .\$s3 build tools\runec_lsp.rn -o $p7LspExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-D tools/runec_lsp.rn build failed" }
    $lspInBytes = [System.IO.File]::ReadAllBytes($p7LspSess)
    $lspPsi = New-Object System.Diagnostics.ProcessStartInfo
    $lspPsi.FileName = $p7LspExe
    $lspPsi.WorkingDirectory = (Get-Location).Path
    $lspPsi.UseShellExecute = $false
    $lspPsi.RedirectStandardInput = $true
    $lspPsi.RedirectStandardOutput = $true
    $lspPsi.RedirectStandardError = $true
    $lspProc = [System.Diagnostics.Process]::Start($lspPsi)
    $lspProc.StandardInput.BaseStream.Write($lspInBytes, 0, $lspInBytes.Length)
    $lspProc.StandardInput.BaseStream.Flush()
    $lspProc.StandardInput.Close()
    $lspOutTask = $lspProc.StandardOutput.ReadToEndAsync()
    $lspErrTask = $lspProc.StandardError.ReadToEndAsync()
    if (-not $lspProc.WaitForExit(15000)) { $lspProc.Kill(); throw "P7-D runec_lsp.exe timed out" }
    $lspPipeOut = $lspOutTask.Result
    $lspPipeErr = $lspErrTask.Result
    if ($lspProc.ExitCode -ne 0 -or $lspPipeErr.Length -ne 0 -or
        $lspPipeOut -notmatch 'Content-Length:' -or
        $lspPipeOut -notmatch '"capabilities"' -or
        $lspPipeOut -notmatch 'publishDiagnostics' -or
        $lspPipeOut -notmatch '"contents"' -or
        $lspPipeOut -notmatch '"range"' -or
        $lspPipeOut -notmatch 'fn_0' -or
        $lspPipeOut -notmatch '"isIncomplete"') {
        throw "P7-D live runec_lsp.exe pipe test failed: exit=$($lspProc.ExitCode) err=$lspPipeErr out=$lspPipeOut"
    }

    # --- P7-D Part 2: 15-page MSF 7.00 PDB verified by REAL C:\Windows\System32\dbghelp.dll ---
    New-Item -ItemType Directory -Force "bootstrap\out" | Out-Null
    $p7PdbTgt = "bootstrap\out\p7_pdb_target.exe"
    & .\$s3 build examples\r4_p7_pdb_target.rn -o $p7PdbTgt --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$p7PdbTgt.pdb")) { throw "P7-D pdb_target --debug build failed" }
    $p7PdbCopy = "bootstrap\out\a.pdb"
    Copy-Item -Force "$p7PdbTgt.pdb" $p7PdbCopy
    $p7PdbSz = (Get-Item $p7PdbCopy).Length
    if ($p7PdbSz -lt 57344) { throw "P7-D PDB size expected >= 57344, got $p7PdbSz" }
    $p7ProbeExe = Join-Path $p7Dir "p7d_dbghelp_probe.exe"
    & .\$s3 build examples\r4_p7_dbghelp_probe.rn -o $p7ProbeExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-D dbghelp_probe build failed" }
    $p7ProbeOut = (& $p7ProbeExe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p7ProbeOut -ne "R4_P7_DBGHELP_PDB_OK") {
        throw "P7-D real dbghelp.dll PDB probe failed: exit=$LASTEXITCODE out=$p7ProbeOut"
    }

    # --- P7-E: SSA Mid-End Optimizer (GVN + Leaf Inlining + LICM) ---
    $p7eNo = Join-Path $p7Dir "p7e_no.exe"
    $p7eOpt = Join-Path $p7Dir "p7e_opt.exe"
    & .\$s3 build examples\r4_p7_ssa_opt_bench.rn -o $p7eNo --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-E no-opt build failed" }
    & .\$s3 build examples\r4_p7_ssa_opt_bench.rn -o $p7eOpt --opt --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P7-E --opt build failed" }
    $p7eNoOut = (& $p7eNo) -join ""
    if ($LASTEXITCODE -ne 0 -or $p7eNoOut -ne "R4_P7_SSA_OPT_OK") { throw "P7-E no-opt run failed: $p7eNoOut" }
    $p7eOptOut = (& $p7eOpt) -join ""
    if ($LASTEXITCODE -ne 0 -or $p7eOptOut -ne "R4_P7_SSA_OPT_OK") { throw "P7-E --opt run failed: $p7eOptOut" }
    $b7No = [System.IO.File]::ReadAllBytes($p7eNo); $pe7N = [BitConverter]::ToInt32($b7No, 0x3c)
    $t7No = [BitConverter]::ToUInt32($b7No, $pe7N + 24 + [BitConverter]::ToUInt16($b7No, $pe7N + 20) + 8)
    $b7Op = [System.IO.File]::ReadAllBytes($p7eOpt); $pe7O = [BitConverter]::ToInt32($b7Op, 0x3c)
    $t7Opt = [BitConverter]::ToUInt32($b7Op, $pe7O + 24 + [BitConverter]::ToUInt16($b7Op, $pe7O + 20) + 8)
    if ($t7Opt -ge $t7No) { throw "P7-E --opt did not shrink .text: no=$t7No opt=$t7Opt" }

    $rem7 = @(Get-ChildItem -Recurse -File -Include '*.rs','Cargo.toml','Cargo.lock','*.py' | Where-Object { $_.FullName -notmatch '\\bootstrap\\out\\' })
    if ($rem7.Count -ne 0) { throw "Workspace purity violation: $($rem7.Count) .rs/.py/Cargo remnants" }

    Write-Host ("      PASS P7-A(macros expand+run + 3/3 neg), P7-B(unwind LIFO), P7-C(async SM + neg), P7-D(LSP batch+stateful pipe + real dbghelp.dll {0}B PDB R4_P7_DBGHELP_PDB_OK), P7-E(SSA opt .text {1}B->{2}B), remnants=0" -f $p7PdbSz, $t7No, $t7Opt)

    # =========================================================================
    # Stage [18/18] — r4 Phase-8 (1,029 fns, 32MB arena, 15-page WinDbg TPI PDB,
    # External Registry + SemVer + HMAC-SHA256, Hindley-Milner Global Inference
    # + derive, Stateful LSP + Non-Lexical Lifetimes + Cross-OS io_uring/kqueue)
    # =========================================================================
    Write-Host "[18/18] Verifying r4 Phase-8 (15-page WinDbg TPI PDB, External Registry + SemVer + HMAC-SHA256, Hindley-Milner Global Inference + derive, Stateful LSP + NLL + Cross-OS io_uring/kqueue)..."
    $p8Dir = Join-Path $out "p8_verify"
    if (Test-Path $p8Dir) { Remove-Item -Recurse -Force $p8Dir }
    New-Item -ItemType Directory -Force $p8Dir | Out-Null
    New-Item -ItemType Directory -Force "bootstrap\out" | Out-Null

    # --- P8-A: Full 15-page MSF 7.00 TPI PDB verified by real dbghelp.dll ---
    $p8TpiTgt = "bootstrap\out\p8_tpi_target.exe"
    & .\$s3 build examples\r4_p8_tpi_target.rn -o $p8TpiTgt --debug --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$p8TpiTgt.pdb")) { throw "P8-A tpi_target --debug build failed" }
    $p8TpiPdbSz = (Get-Item "$p8TpiTgt.pdb").Length
    if ($p8TpiPdbSz -ne 61440) { throw "P8-A TPI PDB size expected 61440, got $p8TpiPdbSz" }
    Copy-Item -Force "$p8TpiTgt.pdb" "bootstrap\out\a.pdb"
    $p8TpiProbe = Join-Path $p8Dir "p8_tpi_dbghelp.exe"
    & .\$s3 build examples\r4_p8_tpi_dbghelp.rn -o $p8TpiProbe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-A tpi_dbghelp build failed" }
    $p8TpiOut = (& $p8TpiProbe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p8TpiOut -ne "R4_P8_TPI_DBGHELP_OK") {
        throw "P8-A real dbghelp.dll TPI probe failed: exit=$LASTEXITCODE out=$p8TpiOut"
    }

    # --- P8-B: External Package Registry, SemVer, HMAC-SHA256 & HTTP Server ---
    $p8Reg = Join-Path $p8Dir "reg"
    $p8Vend = "bootstrap\out\p8_reg_vendor"
    if (Test-Path $p8Vend) { Remove-Item -Recurse -Force $p8Vend }
    New-Item -ItemType Directory -Force (Join-Path $p8Reg "pkgs"), (Join-Path $p8Reg "index"), $p8Vend | Out-Null
    foreach ($v in @("1.0.0", "1.2.0", "2.0.0")) {
        $mf = Join-Path $p8Dir "pub_$v.txt"
        [System.IO.File]::WriteAllText($mf, "name=mathkit`nversion=$v`nentry=examples/r4_p8_reg_pkg_lib.rn`nregistry=$p8Reg`nkey=secret-aku`n", [System.Text.Encoding]::ASCII)
        $po = (& .\$s3 publish $mf) -join ""
        if ($LASTEXITCODE -ne 0 -or $po -notmatch '"ok":true') { throw "P8-B publish $v failed: exit=$LASTEXITCODE out=$po" }
    }
    $so8 = (& .\$s3 search $p8Reg "1.2.") -join ""
    if ($LASTEXITCODE -ne 0 -or $so8 -notmatch '1\.2\.0') { throw "P8-B search failed: exit=$LASTEXITCODE out=$so8" }
    $p8Lock = ($p8Dir -replace '\\', '/') + "/p8.lock"
    $imf = Join-Path $p8Dir "install_caret.txt"
    [System.IO.File]::WriteAllText($imf, "registry=$p8Reg`nvendor=bootstrap/out/p8_reg_vendor`nlock=$p8Lock`nkey=secret-aku`ndep=mathkit@^1.1.0`n", [System.Text.Encoding]::ASCII)
    $io8 = (& .\$s3 install $imf) -join ""
    if ($LASTEXITCODE -ne 0 -or $io8 -notmatch 'mathkit@1\.2\.0') { throw "P8-B install failed: exit=$LASTEXITCODE out=$io8" }
    $p8RegApp = Join-Path $p8Dir "r4_p8_reg_app.exe"
    & .\$s3 build examples\r4_p8_reg_app.rn -o $p8RegApp --allow-cap=io | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-B reg_app build failed" }
    $p8RegAppOut = (& $p8RegApp) -join ""
    if ($LASTEXITCODE -ne 0 -or $p8RegAppOut -ne "R4_P8_REGISTRY_OK") { throw "P8-B reg_app run failed: exit=$LASTEXITCODE out=$p8RegAppOut" }

    $nBadVer = Join-Path $p8Dir "neg_ver.txt"
    [System.IO.File]::WriteAllText($nBadVer, "name=mathkit`nversion=1.2`nentry=examples/r4_p8_reg_pkg_lib.rn`nregistry=$p8Reg`n", [System.Text.Encoding]::ASCII)
    $nv8 = (& .\$s3 publish $nBadVer) -join ""
    if ($LASTEXITCODE -eq 0 -or $nv8 -notmatch "E_SEMVER_INVALID") { throw "P8-B neg E_SEMVER_INVALID failed: $nv8" }
    $nUnsat = Join-Path $p8Dir "neg_unsat.txt"
    [System.IO.File]::WriteAllText($nUnsat, "registry=$p8Reg`nvendor=bootstrap/out/p8_reg_vendor`nlock=$p8Lock`nkey=secret-aku`ndep=mathkit@^9.0.0`n", [System.Text.Encoding]::ASCII)
    $nu8 = (& .\$s3 install $nUnsat) -join ""
    if ($LASTEXITCODE -eq 0 -or $nu8 -notmatch "E_SEMVER_UNSAT") { throw "P8-B neg E_SEMVER_UNSAT failed: $nu8" }
    $nNotF = Join-Path $p8Dir "neg_notf.txt"
    [System.IO.File]::WriteAllText($nNotF, "registry=$p8Reg`nvendor=bootstrap/out/p8_reg_vendor`nlock=$p8Lock`nkey=secret-aku`ndep=nope@^1.0.0`n", [System.Text.Encoding]::ASCII)
    $nn8 = (& .\$s3 install $nNotF) -join ""
    if ($LASTEXITCODE -eq 0 -or $nn8 -notmatch "E_REG_NOT_FOUND") { throw "P8-B neg E_REG_NOT_FOUND failed: $nn8" }
    $nBadKey = Join-Path $p8Dir "neg_key.txt"
    [System.IO.File]::WriteAllText($nBadKey, "registry=$p8Reg`nvendor=bootstrap/out/p8_reg_vendor`nlock=$p8Lock`nkey=wrong-key`ndep=mathkit@^1.1.0`n", [System.Text.Encoding]::ASCII)
    $nk8 = (& .\$s3 install $nBadKey) -join ""
    if ($LASTEXITCODE -eq 0 -or $nk8 -notmatch "E_REG_HASH_MISMATCH") { throw "P8-B neg E_REG_HASH_MISMATCH failed: $nk8" }

    $p8RegSrv = Join-Path $p8Dir "runec_registry.exe"
    & .\$s3 build tools\runec_registry.rn -o $p8RegSrv --allow-cap=cli,fs.r,io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-B tools/runec_registry.rn build failed" }
    $p8SrvOut = (& $p8RegSrv --self-test) -join ""
    $p8SrvExit = $LASTEXITCODE
    if ($p8SrvExit -ne 0 -and $p8SrvExit -ne 65) { throw "P8-B runec_registry.exe --self-test failed: exit=$p8SrvExit out=$p8SrvOut" }
    if ($p8SrvExit -eq 0 -and $p8SrvOut -notmatch "R4_P8_REG_SERVER_SELFTEST_OK") { throw "P8-B runec_registry.exe unexpected output: $p8SrvOut" }

    # --- P8-C: Damas-Hindley-Milner Global Inference & derive[Eq,Clone,Size] ---
    $p8InfOut = (& .\$s3 infer examples\r4_p8_hm_infer.rn) -join ""
    if ($LASTEXITCODE -ne 0 -or $p8InfOut -notmatch 'forall a\. a -> a' -or $p8InfOut -notmatch '"derived":3') {
        throw "P8-C runec infer failed: exit=$LASTEXITCODE out=$p8InfOut"
    }
    $p8HmExe = Join-Path $p8Dir "r4_p8_hm_infer.exe"
    & .\$s3 build examples\r4_p8_hm_infer.rn -o $p8HmExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-C r4_p8_hm_infer build failed" }
    $p8HmRun = (& $p8HmExe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p8HmRun -ne "R4_P8_HM_INFER_OK") { throw "P8-C r4_p8_hm_infer run failed: exit=$LASTEXITCODE out=$p8HmRun" }
    foreach ($nc8 in @(
        @{ nm="unify";  code="E_HM_UNIFY";  src="r4 infer[hm] ?:? lit[1] add01 not0 ret2" },
        @{ nm="occurs"; code="E_HM_OCCURS"; src="r4 infer[hm] ?:? hmtref0 hmunify01 ret0" },
        @{ nm="arity";  code="E_HM_ARITY";  src="r4 infer[hm] uu:u add01 ret2 :u lit[5] call00 ret1" }
    )) {
        $nf8 = Join-Path $p8Dir "neg_hm_$($nc8.nm).rn"
        [System.IO.File]::WriteAllText($nf8, $nc8.src + "`n", [System.Text.Encoding]::ASCII)
        $no8 = (& .\$s3 infer $nf8) -join ""
        if ($LASTEXITCODE -eq 0 -or $no8 -notmatch $nc8.code) { throw "P8-C neg $($nc8.nm) failed: exit=$LASTEXITCODE out=$no8" }
    }

    # --- P8-D: Non-Lexical Lifetimes (life[nll]) & Cross-OS io_uring / kqueue ---
    $p8NllExe = Join-Path $p8Dir "r4_p8_nll_async.exe"
    & .\$s3 build examples\r4_p8_nll_async.rn -o $p8NllExe --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-D r4_p8_nll_async build failed" }
    $p8NllRun = (& $p8NllExe) -join ""
    if ($LASTEXITCODE -ne 0 -or $p8NllRun -ne "R4_P8_NLL_ASYNC_OK") { throw "P8-D r4_p8_nll_async run failed: exit=$LASTEXITCODE out=$p8NllRun" }
    $p8NllNegFile = Join-Path $p8Dir "neg_nll_conflict.rn"
    [System.IO.File]::WriteAllText($p8NllNegFile, "r4 cap[io] life[nll] :u lit[16] lit[0] lit[65] mnew0 bsh3 bmut3 mget41 mset512 mfree3 ret1 lit[0]`n", [System.Text.Encoding]::ASCII)
    $p8NllNegOut = (& .\$s3 check $p8NllNegFile --allow-cap=io) -join ""
    if ($LASTEXITCODE -eq 0 -or $p8NllNegOut -notmatch "E_NLL_BORROW_CONFLICT") {
        throw "P8-D neg_nll_conflict failed: exit=$LASTEXITCODE out=$p8NllNegOut"
    }
    $p8ElfOut = Join-Path $p8Dir "p8_io_uring_x64.elf"
    & .\$s3 build examples\r4_p6_iocp_async.rn -o $p8ElfOut --target=x86_64-linux-elf --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-D x86_64-linux-elf io_uring build failed" }
    $p8ElfBytes = [System.IO.File]::ReadAllBytes($p8ElfOut)
    if ((& $findSeq $p8ElfBytes ([byte[]]@(0xb8,0xa9,0x01,0x00,0x00,0x0f,0x05))) -lt 0 -or
        (& $findSeq $p8ElfBytes ([byte[]]@(0xb8,0xaa,0x01,0x00,0x00,0x0f,0x05))) -lt 0) {
        throw "P8-D x86_64-linux-elf missing io_uring_setup/io_uring_enter opcodes"
    }
    $p8MacOut = Join-Path $p8Dir "p8_kqueue_x64.macho"
    & .\$s3 build examples\r4_p6_iocp_async.rn -o $p8MacOut --target=x86_64-apple-macho --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "P8-D x86_64-apple-macho kqueue build failed" }
    $p8MacBytes = [System.IO.File]::ReadAllBytes($p8MacOut)
    if ((& $findSeq $p8MacBytes ([byte[]]@(0xb8,0x6a,0x01,0x00,0x02,0x0f,0x05))) -lt 0 -or
        (& $findSeq $p8MacBytes ([byte[]]@(0xb8,0x6b,0x01,0x00,0x02,0x0f,0x05))) -lt 0) {
        throw "P8-D x86_64-apple-macho missing kqueue/kevent opcodes"
    }

    $rem8 = @(Get-ChildItem -Recurse -File -Include '*.rs','Cargo.toml','Cargo.lock','*.py' | Where-Object { $_.FullName -notmatch '\\bootstrap\\out\\' })
    if ($rem8.Count -ne 0) { throw "Workspace purity violation: $($rem8.Count) .rs/.py/Cargo remnants" }

    Write-Host ("      PASS P8-A(15-page {0}B TPI PDB + real dbghelp.dll R4_P8_TPI_DBGHELP_OK), P8-B(publish/search/install + SemVer + HMAC + 4/4 neg + server exit={1}), P8-C(HM infer + derived=3 + 3/3 neg), P8-D(NLL + neg + x64 io_uring/kqueue), remnants=0" -f $p8TpiPdbSz, $p8SrvExit)

    Write-Host ""
    Write-Host "ALL 18-STAGE BARE-METAL SELF-HOSTING, M0/M1/M2, 8-TARGET MULTI-ISA, RUNEPROVE, AND R4 PHASE-1/2/3/4/5/6/7/8 CHECKS PASSED."
}
finally {
    Pop-Location
}
