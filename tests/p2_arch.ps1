param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir = 'bootstrap/out/p2-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $count = 0

    function Check-Elf([string]$path, [int]$expectedClass, [int]$expectedMachine) {
        $b = [IO.File]::ReadAllBytes((Resolve-Path $path))
        if ($b.Length -lt 64 -or [BitConverter]::ToUInt32($b, 0) -ne 1179403647) {
            throw "Invalid ELF magic: $path"
        }
        if ($b[4] -ne $expectedClass) {
            throw "ELF class mismatch on $path : got $($b[4]), want $expectedClass"
        }
        $mach = [BitConverter]::ToUInt16($b, 18)
        if ($mach -ne $expectedMachine) {
            throw "ELF e_machine mismatch on $path : got $mach, want $expectedMachine"
        }
    }

    function Check-MachO([string]$path, [uint32]$expectedCpu) {
        $b = [IO.File]::ReadAllBytes((Resolve-Path $path))
        if ($b.Length -lt 32 -or [BitConverter]::ToUInt32($b, 0) -ne [uint32]4277009103) {
            throw "Invalid Mach-O64 magic: $path"
        }
        $cpu = [BitConverter]::ToUInt32($b, 4)
        if ($cpu -ne $expectedCpu) {
            throw "Mach-O64 cputype mismatch on $path : got $cpu, want $expectedCpu"
        }
    }

    # 1. AArch64 ELF64 (183) & Mach-O64 (0x0100000C = 16777228)
    foreach ($ex in @('examples/r4_p4_arm64.rn','examples/r4_p5_arm64_full.rn','examples/r4_p6_arm64_mem_call.rn')) {
        $name = [IO.Path]::GetFileNameWithoutExtension($ex)
        $elf = "$dir/$name.elf"
        $mac = "$dir/$name.macho"
        & $Compiler build $ex -o $elf --target=aarch64-linux-elf --allow-cap=io,ffi | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed $ex -> aarch64-linux-elf" }
        Check-Elf $elf 2 183
        $count++
        & $Compiler build $ex -o $mac --target=aarch64-apple-macho --allow-cap=io,ffi | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed $ex -> aarch64-apple-macho" }
        Check-MachO $mac 16777228
        $count++
    }

    # 2. RISC-V RV32IM (ELF32, e_machine=243) & RV64IM (ELF64, e_machine=243)
    $rv32 = "$dir/bare32.elf"
    $rv64 = "$dir/bare64.elf"
    & $Compiler build examples/bare32.rn -o $rv32 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed bare32.rn" }
    Check-Elf $rv32 1 243
    $count++
    & $Compiler build examples/bare64.rn -o $rv64 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed bare64.rn" }
    Check-Elf $rv64 2 243
    $count++

    # 3. x86-64 Linux ELF64 (62) & macOS Mach-O64 (0x01000007 = 16777223)
    $x64Elf = "$dir/iocp_x64.elf"
    $x64Mac = "$dir/iocp_x64.macho"
    & $Compiler build examples/r4_p6_iocp_async.rn -o $x64Elf --target=x86_64-linux-elf --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed x86_64-linux-elf" }
    Check-Elf $x64Elf 2 62
    $count++
    & $Compiler build examples/r4_p6_iocp_async.rn -o $x64Mac --target=x86_64-apple-macho --allow-cap=io,ffi | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed x86_64-apple-macho" }
    Check-MachO $x64Mac 16777223
    $count++

    Write-Host "PASS $count multi-architecture target checks (AArch64 ELF64/Mach-O64, RV32IM/RV64IM ELF, x86-64 ELF64/Mach-O64)"
} finally {
    Pop-Location
}
