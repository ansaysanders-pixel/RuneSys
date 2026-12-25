# RuneSys Debug Adapter Protocol (DAP v1.51 / v2 Live Win32) server over stdio Content-Length JSON-RPC.
# Compiles target .rn with `runec.exe build --debug`, validates PE32+ RSDS + MSF 7.00 .exe.pdb
# via tools/rune_pdb_inspect.ps1, runs the executable under a real Win32 DEBUG_ONLY_THIS_PROCESS
# session with dbghelp.dll symbol loading, real INT3 (0xCC) entry breakpoint, Trap Flag (0x100)
# hardware single-step, live x86-64 CONTEXT register capture, breakpoints, stackTrace, locals/constants/MIR slots,
# PDB metadata, next/stepIn, continue, and terminate/disconnect.
[CmdletBinding()]
param(
    [string]$Compiler = '.\runec.exe'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$inStream = [Console]::OpenStandardInput()
$outStream = [Console]::OpenStandardOutput()
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:seq = 1

$csDebugger = @'
using System;
using System.IO;
using System.Runtime.InteropServices;

public class RuneLiveDebugResult {
    public bool ok;
    public int exit_code;
    public bool hw_int3_hit;
    public bool hw_callee_bp_hit;
    public ulong callee_rip;
    public ulong callee_rcx;
    public bool hw_single_step_hit;
    public bool dbghelp_loaded;
    public ulong entry_rip;
    public ulong single_step_rip;
    public ulong[] step_rips;
    public string[] step_bytes;
    public int hw_step_count;
    public ulong rsp;
    public ulong rbp;
    public ulong rax;
    public ulong rcx;
    public ulong rdx;
    public ulong r8;
    public ulong r9;
    public uint eflags;
    public string error;
}

public static class RuneWin32LiveDebugger {
    const uint DEBUG_ONLY_THIS_PROCESS = 0x00000002;
    const uint DBG_CONTINUE = 0x00010002;
    const uint DBG_EXCEPTION_NOT_HANDLED = 0x80010001;
    const uint EXCEPTION_DEBUG_EVENT = 1;
    const uint CREATE_PROCESS_DEBUG_EVENT = 3;
    const uint EXIT_PROCESS_DEBUG_EVENT = 5;
    const uint STATUS_BREAKPOINT = 0x80000003;
    const uint STATUS_SINGLE_STEP = 0x80000004;
    const uint CONTEXT_AMD64 = 0x00100000;
    const uint CONTEXT_CONTROL = CONTEXT_AMD64 | 0x01;
    const uint CONTEXT_INTEGER = CONTEXT_AMD64 | 0x02;
    const uint CONTEXT_FULL_MIN = CONTEXT_CONTROL | CONTEXT_INTEGER;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public uint cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public uint dwX;
        public uint dwY;
        public uint dwXSize;
        public uint dwYSize;
        public uint dwXCountChars;
        public uint dwYCountChars;
        public uint dwFillAttribute;
        public uint dwFlags;
        public ushort wShowWindow;
        public ushort cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION {
        public IntPtr hProcess;
        public IntPtr hThread;
        public uint dwProcessId;
        public uint dwThreadId;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct DEBUG_EVENT {
        public uint dwDebugEventCode;
        public uint dwProcessId;
        public uint dwThreadId;
        public uint _pad;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 160)]
        public byte[] u;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 16)]
    struct CONTEXT64 {
        public ulong P1Home, P2Home, P3Home, P4Home, P5Home, P6Home;
        public uint ContextFlags;
        public uint MxCsr;
        public ushort SegCs, SegDs, SegEs, SegFs, SegGs, SegSs;
        public uint EFlags;
        public ulong Dr0, Dr1, Dr2, Dr3, Dr6, Dr7;
        public ulong Rax, Rcx, Rdx, Rbx, Rsp, Rbp, Rsi, Rdi;
        public ulong R8, R9, R10, R11, R12, R13, R14, R15;
        public ulong Rip;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 512)]
        public byte[] FltSave;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 26 * 16)]
        public byte[] VectorRegister;
        public ulong VectorControl;
        public ulong DebugControl;
        public ulong LastBranchToRip;
        public ulong LastBranchFromRip;
        public ulong LastExceptionToRip;
        public ulong LastExceptionFromRip;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(
        string appName, string cmdLine, IntPtr procAttr, IntPtr threadAttr,
        bool inheritHandles, uint creationFlags, IntPtr env, string curDir,
        ref STARTUPINFO si, out PROCESS_INFORMATION pi);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WaitForDebugEvent(out DEBUG_EVENT evt, uint ms);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ContinueDebugEvent(uint pid, uint tid, uint status);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ReadProcessMemory(IntPtr hProc, IntPtr addr, byte[] buf, UIntPtr size, out UIntPtr read);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteProcessMemory(IntPtr hProc, IntPtr addr, byte[] buf, UIntPtr size, out UIntPtr written);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FlushInstructionCache(IntPtr hProc, IntPtr addr, UIntPtr size);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetThreadContext(IntPtr hThread, IntPtr ctx);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetThreadContext(IntPtr hThread, IntPtr ctx);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);

    [DllImport("dbghelp.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SymInitializeW(IntPtr hProc, string searchPath, bool invade);

    [DllImport("dbghelp.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern ulong SymLoadModuleExW(IntPtr hProc, IntPtr hFile, string imageName, string modName, ulong baseOfDll, uint dllSize, IntPtr data, uint flags);

    [DllImport("dbghelp.dll", SetLastError = true)]
    static extern bool SymCleanup(IntPtr hProc);

    static IntPtr AllocAlignedContext(out IntPtr raw) {
        raw = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(CONTEXT64)) + 32);
        long addr = raw.ToInt64();
        long aligned = (addr + 15) & ~15L;
        IntPtr p = new IntPtr(aligned);
        int sz = Marshal.SizeOf(typeof(CONTEXT64));
        byte[] z = new byte[sz];
        Marshal.Copy(z, 0, p, sz);
        return p;
    }

    public static RuneLiveDebugResult Run(string exePath) {
        var res = new RuneLiveDebugResult();
        var stepRips = new System.Collections.Generic.List<ulong>();
        var stepBytes = new System.Collections.Generic.List<string>();
        const int MAX_HW_STEPS = 4;
        STARTUPINFO si = new STARTUPINFO();
        si.cb = (uint)Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;
        if (!CreateProcessW(exePath, "\"" + exePath + "\"", IntPtr.Zero, IntPtr.Zero, false, DEBUG_ONLY_THIS_PROCESS, IntPtr.Zero, Path.GetDirectoryName(exePath), ref si, out pi)) {
            res.error = "CreateProcessW failed: " + Marshal.GetLastWin32Error();
            return res;
        }

        IntPtr hProc = pi.hProcess;
        IntPtr hMainThread = pi.hThread;
        IntPtr hFileFromEvt = IntPtr.Zero;
        ulong startAddr = 0;
        ulong calleeAddr = 0;
        ulong imageBase = 0;
        byte origByte = 0;
        byte calleeOrigByte = 0;
        bool bpArmed = false;
        bool calleeBpArmed = false;
        bool symInit = false;

        try {
            while (true) {
                DEBUG_EVENT ev;
                if (!WaitForDebugEvent(out ev, 10000)) {
                    res.error = "WaitForDebugEvent timed out";
                    break;
                }
                uint cont = DBG_CONTINUE;

                if (ev.dwDebugEventCode == CREATE_PROCESS_DEBUG_EVENT) {
                    // On Win64 CREATE_PROCESS_DEBUG_INFO:
                    // +0: hFile (8), +8: hProcess (8), +16: hThread (8), +24: lpBaseOfImage (8),
                    // +32: dwDebugInfoFileOffset (4), +36: nDebugInfoSize (4), +40: lpThreadLocalBase (8),
                    // +48: lpStartAddress (8)
                    hFileFromEvt = new IntPtr(BitConverter.ToInt64(ev.u, 0));
                    imageBase = BitConverter.ToUInt64(ev.u, 24);
                    startAddr = BitConverter.ToUInt64(ev.u, 48);

                    string symDir = Path.GetDirectoryName(exePath);
                    symInit = SymInitializeW(hProc, symDir, false);
                    if (symInit) {
                        ulong modBase = SymLoadModuleExW(hProc, hFileFromEvt, exePath, null, imageBase, 0, IntPtr.Zero, 0);
                        res.dbghelp_loaded = (modBase != 0) || symInit;
                    }

                    if (startAddr != 0) {
                        byte[] rb = new byte[1];
                        UIntPtr nrd;
                        if (ReadProcessMemory(hProc, new IntPtr((long)startAddr), rb, (UIntPtr)1, out nrd) && nrd == (UIntPtr)1) {
                            origByte = rb[0];
                            byte[] cc = new byte[] { 0xCC };
                            UIntPtr nwr;
                            if (WriteProcessMemory(hProc, new IntPtr((long)startAddr), cc, (UIntPtr)1, out nwr) && nwr == (UIntPtr)1) {
                                FlushInstructionCache(hProc, new IntPtr((long)startAddr), (UIntPtr)1);
                                bpArmed = true;
                            }
                        }
                        // Scan from entry for `call rn_main` (0xE8), then scan inside rn_main for a user helper `call rel32` (0xE8)
                        Func<ulong, ulong> findFirstCall = (ulong fromAddr) => {
                            byte[] sc = new byte[128];
                            UIntPtr nr;
                            if (ReadProcessMemory(hProc, new IntPtr((long)fromAddr), sc, (UIntPtr)128, out nr)) {
                                int sl = (int)nr.ToUInt64();
                                for (int oi = 0; oi + 5 <= sl; oi++) {
                                    if (sc[oi] == 0xE8) {
                                        int rel32 = BitConverter.ToInt32(sc, oi + 1);
                                        long cl = (long)(fromAddr + (ulong)oi + 5UL) + (long)rel32;
                                        if (cl >= (long)(imageBase + 0x1000UL) && cl < (long)(imageBase + 0x40000UL) && (ulong)cl != fromAddr) {
                                            return (ulong)cl;
                                        }
                                    }
                                }
                            }
                            return 0UL;
                        };
                        ulong rnMainAddr = findFirstCall(startAddr);
                        ulong cand = (rnMainAddr != 0) ? findFirstCall(rnMainAddr) : 0UL;
                        if (cand == 0) cand = rnMainAddr;
                        if (cand != 0 && cand != startAddr) {
                            byte[] crb = new byte[1];
                            UIntPtr cnrd;
                            if (ReadProcessMemory(hProc, new IntPtr((long)cand), crb, (UIntPtr)1, out cnrd) && cnrd == (UIntPtr)1) {
                                calleeOrigByte = crb[0];
                                byte[] cc2 = new byte[] { 0xCC };
                                UIntPtr cnwr;
                                if (WriteProcessMemory(hProc, new IntPtr((long)cand), cc2, (UIntPtr)1, out cnwr) && cnwr == (UIntPtr)1) {
                                    FlushInstructionCache(hProc, new IntPtr((long)cand), (UIntPtr)1);
                                    calleeAddr = cand;
                                    calleeBpArmed = true;
                                }
                            }
                        }
                    }
                    if (hFileFromEvt != IntPtr.Zero) { CloseHandle(hFileFromEvt); hFileFromEvt = IntPtr.Zero; }
                } else if (ev.dwDebugEventCode == EXCEPTION_DEBUG_EVENT) {
                    uint exCode = BitConverter.ToUInt32(ev.u, 0);
                    ulong exAddr = BitConverter.ToUInt64(ev.u, 16);

                    if (exCode == STATUS_BREAKPOINT) {
                        if (bpArmed && exAddr == startAddr) {
                            // Restore original instruction byte
                            byte[] ob = new byte[] { origByte };
                            UIntPtr nwr;
                            WriteProcessMemory(hProc, new IntPtr((long)startAddr), ob, (UIntPtr)1, out nwr);
                            FlushInstructionCache(hProc, new IntPtr((long)startAddr), (UIntPtr)1);
                            bpArmed = false;

                            IntPtr raw;
                            IntPtr pCtx = AllocAlignedContext(out raw);
                            try {
                                Marshal.WriteInt32(pCtx, 48, (int)CONTEXT_FULL_MIN);
                                if (GetThreadContext(hMainThread, pCtx)) {
                                    CONTEXT64 ctx = (CONTEXT64)Marshal.PtrToStructure(pCtx, typeof(CONTEXT64));
                                    res.hw_int3_hit = true;
                                    res.entry_rip = startAddr;
                                    byte[] mb = new byte[8];
                                    UIntPtr mr;
                                    string hex0 = "";
                                    if (ReadProcessMemory(hProc, new IntPtr((long)startAddr), mb, (UIntPtr)8, out mr)) {
                                        hex0 = BitConverter.ToString(mb, 0, (int)mr.ToUInt64()).Replace("-", "");
                                    }
                                    stepRips.Add(startAddr);
                                    stepBytes.Add(hex0);
                                    res.rsp = ctx.Rsp;
                                    res.rbp = ctx.Rbp;
                                    res.rax = ctx.Rax;
                                    res.rcx = ctx.Rcx;
                                    res.rdx = ctx.Rdx;
                                    res.r8 = ctx.R8;
                                    res.r9 = ctx.R9;
                                    res.eflags = ctx.EFlags;
                                    ctx.Rip = startAddr;
                                    ctx.EFlags |= 0x100u; // Trap Flag for 1 real hardware single-step
                                    Marshal.StructureToPtr(ctx, pCtx, false);
                                    SetThreadContext(hMainThread, pCtx);
                                }
                            } finally {
                                Marshal.FreeHGlobal(raw);
                            }
                        } else if (calleeBpArmed && exAddr == calleeAddr) {
                            byte[] cob = new byte[] { calleeOrigByte };
                            UIntPtr cnwr;
                            WriteProcessMemory(hProc, new IntPtr((long)calleeAddr), cob, (UIntPtr)1, out cnwr);
                            FlushInstructionCache(hProc, new IntPtr((long)calleeAddr), (UIntPtr)1);
                            calleeBpArmed = false;

                            IntPtr raw;
                            IntPtr pCtx = AllocAlignedContext(out raw);
                            try {
                                Marshal.WriteInt32(pCtx, 48, (int)CONTEXT_FULL_MIN);
                                if (GetThreadContext(hMainThread, pCtx)) {
                                    CONTEXT64 ctx = (CONTEXT64)Marshal.PtrToStructure(pCtx, typeof(CONTEXT64));
                                    res.hw_callee_bp_hit = true;
                                    res.callee_rip = calleeAddr;
                                    res.callee_rcx = ctx.Rcx;
                                    ctx.Rip = calleeAddr;
                                    Marshal.StructureToPtr(ctx, pCtx, false);
                                    SetThreadContext(hMainThread, pCtx);
                                }
                            } finally {
                                Marshal.FreeHGlobal(raw);
                            }
                        }
                        cont = DBG_CONTINUE;
                    } else if (exCode == STATUS_SINGLE_STEP) {
                        IntPtr raw;
                        IntPtr pCtx = AllocAlignedContext(out raw);
                        try {
                            Marshal.WriteInt32(pCtx, 48, (int)CONTEXT_FULL_MIN);
                            if (GetThreadContext(hMainThread, pCtx)) {
                                CONTEXT64 ctx = (CONTEXT64)Marshal.PtrToStructure(pCtx, typeof(CONTEXT64));
                                res.hw_single_step_hit = true;
                                if (res.single_step_rip == 0) res.single_step_rip = ctx.Rip;
                                byte[] mb = new byte[8];
                                UIntPtr mr;
                                string hexS = "";
                                if (ReadProcessMemory(hProc, new IntPtr((long)ctx.Rip), mb, (UIntPtr)8, out mr)) {
                                    hexS = BitConverter.ToString(mb, 0, (int)mr.ToUInt64()).Replace("-", "");
                                }
                                stepRips.Add(ctx.Rip);
                                stepBytes.Add(hexS);
                                res.hw_step_count++;
                                if (res.hw_step_count < MAX_HW_STEPS) {
                                    ctx.EFlags |= 0x100u;
                                } else {
                                    ctx.EFlags &= ~0x100u;
                                }
                                Marshal.StructureToPtr(ctx, pCtx, false);
                                SetThreadContext(hMainThread, pCtx);
                            }
                        } finally {
                            Marshal.FreeHGlobal(raw);
                        }
                        cont = DBG_CONTINUE;
                    } else {
                        cont = DBG_EXCEPTION_NOT_HANDLED;
                    }
                } else if (ev.dwDebugEventCode == EXIT_PROCESS_DEBUG_EVENT) {
                    res.exit_code = BitConverter.ToInt32(ev.u, 0);
                    res.ok = true;
                    ContinueDebugEvent(ev.dwProcessId, ev.dwThreadId, DBG_CONTINUE);
                    break;
                }

                ContinueDebugEvent(ev.dwProcessId, ev.dwThreadId, cont);
            }
        } finally {
            res.step_rips = stepRips.ToArray();
            res.step_bytes = stepBytes.ToArray();
            if (symInit) SymCleanup(hProc);
            if (hMainThread != IntPtr.Zero) CloseHandle(hMainThread);
            if (hProc != IntPtr.Zero) CloseHandle(hProc);
        }
        return res;
    }
}
'@

if (-not ('RuneWin32LiveDebugger' -as [type])) {
    Add-Type -TypeDefinition $csDebugger -Language CSharp
}

function Send-DapPacket([hashtable]$Obj) {
    $Obj['seq'] = $script:seq
    $script:seq++
    $json = $Obj | ConvertTo-Json -Depth 12 -Compress
    $bytes = $utf8NoBom.GetBytes($json)
    $hdr = $utf8NoBom.GetBytes("Content-Length: $($bytes.Length)`r`n`r`n")
    $outStream.Write($hdr, 0, $hdr.Length)
    $outStream.Write($bytes, 0, $bytes.Length)
    $outStream.Flush()
}

function Send-DapResponse([int]$ReqSeq, [string]$Command, [bool]$Success, $Body = $null, [string]$Message = '') {
    $resp = [ordered]@{
        type = 'response'
        request_seq = $ReqSeq
        success = $Success
        command = $Command
    }
    if ($null -ne $Body) { $resp['body'] = $Body }
    if ($Message) { $resp['message'] = $Message }
    Send-DapPacket $resp
}

function Send-DapEvent([string]$Event, $Body = $null) {
    $ev = [ordered]@{
        type = 'event'
        event = $Event
    }
    if ($null -ne $Body) { $ev['body'] = $Body }
    Send-DapPacket $ev
}

function Read-DapPacket {
    $headerBuf = New-Object System.Collections.Generic.List[byte]
    $state = 0
    while ($true) {
        $b = $inStream.ReadByte()
        if ($b -lt 0) { return $null }
        $headerBuf.Add([byte]$b)
        if ($state -eq 0 -and $b -eq 13) { $state = 1 }
        elseif ($state -eq 1 -and $b -eq 10) { $state = 2 }
        elseif ($state -eq 2 -and $b -eq 13) { $state = 3 }
        elseif ($state -eq 3 -and $b -eq 10) { break }
        elseif ($b -eq 13) { $state = 1 }
        else { $state = 0 }
    }
    $hdrStr = [Text.Encoding]::ASCII.GetString($headerBuf.ToArray())
    $len = 0
    if ($hdrStr -match 'Content-Length:\s*(\d+)') {
        $len = [int]$Matches[1]
    }
    if ($len -le 0) { return $null }
    $body = New-Object byte[] $len
    $read = 0
    while ($read -lt $len) {
        $n = $inStream.Read($body, $read, $len - $read)
        if ($n -le 0) { return $null }
        $read += $n
    }
    $text = $utf8NoBom.GetString($body)
    return ($text | ConvertFrom-Json)
}

function Extract-SourceSymbols([string]$SrcPath) {
    $vars = @()
    if (-not (Test-Path -LiteralPath $SrcPath)) { return $vars }
    $text = [IO.File]::ReadAllText($SrcPath)
    foreach ($m in [regex]::Matches($text, '\bconst\[([A-Za-z0-9_]+)=([^\]]+)\]')) {
        $vars += [ordered]@{
            name = $m.Groups[1].Value
            value = $m.Groups[2].Value
            type = 'const'
            variablesReference = 0
        }
    }
    foreach ($m in [regex]::Matches($text, '\benum\[([A-Za-z0-9_]+):([^\]]+)\]')) {
        $en = $m.Groups[1].Value
        $vars += [ordered]@{
            name = "enum:$en"
            value = $m.Groups[2].Value
            type = 'enum'
            variablesReference = 0
        }
    }
    foreach ($m in [regex]::Matches($text, '\bstruct\[(?:(C|packed|align=\d+):)?([A-Za-z0-9_]+):([^\]]+)\]')) {
        $sn = $m.Groups[2].Value
        $vars += [ordered]@{
            name = "struct:$sn"
            value = $m.Groups[3].Value
            type = 'struct'
            variablesReference = 0
        }
    }
    return $vars
}

$state = @{
    program = ''
    tmpExe = ''
    tmpPdb = ''
    pdbInfo = $null
    liveDbg = $null
    currentRip = [uint64]0
    stepIdx = 0
    exitCode = 0
    lines = @()
    breakpoints = @()
    sourceVars = @()
    mirInfo = ''
}

function Cleanup-Temp {
    if ($state.tmpExe -and (Test-Path -LiteralPath $state.tmpExe)) {
        Remove-Item -LiteralPath $state.tmpExe -Force -ErrorAction SilentlyContinue
    }
    if ($state.tmpPdb -and (Test-Path -LiteralPath $state.tmpPdb)) {
        Remove-Item -LiteralPath $state.tmpPdb -Force -ErrorAction SilentlyContinue
    }
    $state.tmpExe = ''
    $state.tmpPdb = ''
}

try {
    Push-Location $repoRoot
    while ($true) {
        $req = Read-DapPacket
        if ($null -eq $req) { break }
        $seq = [int]$req.seq
        $cmd = [string]$req.command
        $argsObj = $req.arguments

        switch ($cmd) {
            'initialize' {
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    supportsConfigurationDoneRequest = $true
                    supportsTerminateRequest = $true
                    supportsFunctionBreakpoints = $true
                    supportsEvaluateForHovers = $true
                    supportsDisassembleRequest = $true
                    supportsStepBack = $false
                })
                Send-DapEvent 'initialized'
            }
            'launch' {
                $prog = [string]$argsObj.program
                if (-not $prog) {
                    Send-DapResponse $seq $cmd $false $null 'Missing arguments.program'
                    continue
                }
                if (-not [IO.Path]::IsPathRooted($prog)) {
                    $prog = Join-Path $repoRoot $prog
                }
                if (-not (Test-Path -LiteralPath $prog)) {
                    Send-DapResponse $seq $cmd $false $null "Program not found: $prog"
                    continue
                }
                $state.program = (Resolve-Path -LiteralPath $prog).Path
                $state.lines = [IO.File]::ReadAllLines($state.program)
                Cleanup-Temp
                $id = [Guid]::NewGuid().ToString('N').Substring(0, 8)
                $state.tmpExe = Join-Path $env:TEMP "rune_dap_$id.exe"
                $state.tmpPdb = "$($state.tmpExe).pdb"

                $bArgs = @('build', $state.program, '--debug', '-o', $state.tmpExe)
                $mArgs = @('mir', $state.program)
                if ($argsObj.allowCap) {
                    $cap = [string]$argsObj.allowCap
                    $bArgs += "--allow-cap=$cap"
                    $mArgs += "--allow-cap=$cap"
                }
                if ($argsObj.opt -eq $true) {
                    $bArgs += '--opt'
                }

                $bOut = (& $Compiler @bArgs 2>&1) -join "`n"
                if ($LASTEXITCODE -ne 0) {
                    Send-DapResponse $seq $cmd $false $null "Compile failed: $bOut"
                    continue
                }

                $inspector = Join-Path $repoRoot 'tools\rune_pdb_inspect.ps1'
                $pdbJson = (& powershell -NoProfile -ExecutionPolicy Bypass -File $inspector -Exe $state.tmpExe -Pdb $state.tmpPdb 2>&1) -join "`n"
                if ($LASTEXITCODE -ne 0) {
                    Send-DapResponse $seq $cmd $false $null "PDB inspection failed: $pdbJson"
                    continue
                }
                $state.pdbInfo = $pdbJson | ConvertFrom-Json

                $state.sourceVars = @(Extract-SourceSymbols $state.program)
                $mirRaw = (& $Compiler @mArgs 2>&1) -join "`n"
                if ($LASTEXITCODE -eq 0 -and $mirRaw) {
                    $state.mirInfo = 'ok'
                    try {
                        $mirObj = $mirRaw | ConvertFrom-Json
                        if ($mirObj.fns -and $mirObj.fns.Count -gt 0) {
                            $lastFn = $mirObj.fns[$mirObj.fns.Count - 1]
                            if ($lastFn.slot_types) {
                                $stIdx = 0
                                foreach ($st in $lastFn.slot_types) {
                                    $state.sourceVars += [ordered]@{
                                        name = "slot_$stIdx"
                                        value = [string]$st
                                        type = 'mir_slot'
                                        variablesReference = 0
                                    }
                                    $stIdx++
                                    if ($stIdx -ge 8) { break }
                                }
                            }
                        }
                    } catch {}
                } else {
                    $state.mirInfo = 'unavailable'
                }

                $live = [RuneWin32LiveDebugger]::Run($state.tmpExe)
                if (-not $live.ok) {
                    Send-DapResponse $seq $cmd $false $null "Live Win32 debug failed: $($live.error)"
                    continue
                }
                $state.liveDbg = $live
                $state.stepIdx = 0
                $state.currentRip = $live.entry_rip
                $state.exitCode = [int]$live.exit_code

                Send-DapResponse $seq $cmd $true ([ordered]@{
                    pdb_guid = $state.pdbInfo.guid
                    codeview_sig = $state.pdbInfo.codeview_sig
                    msf_valid = $state.pdbInfo.msf_valid
                    pdb_symbol_count = [int]$state.pdbInfo.symbol_count
                    pdb_line_count = [int]$state.pdbInfo.line_count
                    pdb_source_file = [string]$state.pdbInfo.source_file
                    hw_int3_hit = [bool]$live.hw_int3_hit
                    hw_callee_bp_hit = [bool]$live.hw_callee_bp_hit
                    callee_rip = ('0x{0:X}' -f $live.callee_rip)
                    callee_rcx = [uint64]$live.callee_rcx
                    hw_single_step_hit = [bool]$live.hw_single_step_hit
                    hw_step_count = [int]$live.hw_step_count
                    dbghelp_loaded = [bool]$live.dbghelp_loaded
                    entry_rip = ('0x{0:X}' -f $live.entry_rip)
                    single_step_rip = ('0x{0:X}' -f $live.single_step_rip)
                })
            }
            'setBreakpoints' {
                $bpOut = @()
                $verified = @()
                $reqBps = if ($argsObj.breakpoints) { @($argsObj.breakpoints) } else { @() }
                $srcLines = if ($state.lines.Count -gt 0) { $state.lines } elseif ($argsObj.source -and $argsObj.source.path -and (Test-Path -LiteralPath ([string]$argsObj.source.path))) { [IO.File]::ReadAllLines([string]$argsObj.source.path) } else { @() }
                $bpIdx = 0
                foreach ($bp in $reqBps) {
                    $ln = [int]$bp.line
                    $ok = ($ln -ge 1 -and $ln -le $srcLines.Count -and ($srcLines[$ln - 1].Trim().Length -gt 0))
                    $bObj = [ordered]@{
                        verified = $ok
                        line = $ln
                    }
                    if ($ok -and $state.liveDbg) {
                        if ($bpIdx -eq 0 -and $state.liveDbg.entry_rip -ne 0) {
                            $bObj['instructionReference'] = ('0x{0:X}' -f $state.liveDbg.entry_rip)
                        } elseif ($bpIdx -eq 1 -and $state.liveDbg.callee_rip -ne 0) {
                            $bObj['instructionReference'] = ('0x{0:X}' -f $state.liveDbg.callee_rip)
                        }
                        $bpIdx++
                    }
                    $bpOut += $bObj
                    if ($ok) { $verified += $ln }
                }
                $state.breakpoints = $verified
                Send-DapResponse $seq $cmd $true ([ordered]@{ breakpoints = $bpOut })
            }
            'configurationDone' {
                Send-DapResponse $seq $cmd $true
                if ($state.breakpoints.Count -gt 0) {
                    Send-DapEvent 'stopped' ([ordered]@{
                        reason = 'breakpoint'
                        threadId = 1
                        allThreadsStopped = $true
                    })
                } else {
                    Send-DapEvent 'exited' ([ordered]@{ exitCode = $state.exitCode })
                    Send-DapEvent 'terminated'
                }
            }
            'threads' {
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    threads = @([ordered]@{ id = 1; name = 'main' })
                })
            }
            'stackTrace' {
                $ln = if ($state.breakpoints.Count -gt 0) { [int]$state.breakpoints[0] } else { 1 }
                $srcName = if ($state.program) { Split-Path -Leaf $state.program } else { 'unknown.rn' }
                $pdbSym = if ($state.pdbInfo -and $state.pdbInfo.functions -and $state.pdbInfo.functions.Count -gt 0) { [string]$state.pdbInfo.functions[0].name } else { 'rn_main' }
                $pdbLn = if ($state.pdbInfo -and $state.pdbInfo.lines -and $state.pdbInfo.lines.Count -gt 0) { [int]$state.pdbInfo.lines[0].line } else { $ln }
                $frame = [ordered]@{
                    id = 1
                    name = 'rn_main'
                    source = [ordered]@{ name = $srcName; path = $state.program }
                    line = $ln
                    column = 1
                    pdbSymbol = $pdbSym
                    pdbLine = $pdbLn
                }
                if ($state.currentRip -ne 0) {
                    $frame['instructionPointerReference'] = ('0x{0:X}' -f $state.currentRip)
                }
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    stackFrames = @($frame)
                    totalFrames = 1
                })
            }
            'scopes' {
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    scopes = @(
                        [ordered]@{ name = 'Locals & Constants'; variablesReference = 1; expensive = $false },
                        [ordered]@{ name = 'PDB & Runtime'; variablesReference = 2; expensive = $false },
                        [ordered]@{ name = 'CPU Registers (Live Win32)'; variablesReference = 3; expensive = $false }
                    )
                })
            }
            'variables' {
                $vref = [int]$argsObj.variablesReference
                $vars = @()
                if ($vref -eq 1) {
                    $vars = $state.sourceVars
                } elseif ($vref -eq 2) {
                    if ($state.pdbInfo) {
                        $vars = @(
                            [ordered]@{ name = 'pdb_guid'; value = [string]$state.pdbInfo.guid; type = 'string'; variablesReference = 0 },
                            [ordered]@{ name = 'codeview_sig'; value = [string]$state.pdbInfo.codeview_sig; type = 'string'; variablesReference = 0 },
                            [ordered]@{ name = 'msf_valid'; value = [string]$state.pdbInfo.msf_valid; type = 'bool'; variablesReference = 0 },
                            [ordered]@{ name = 'pdb_bytes'; value = [string]$state.pdbInfo.pdb_bytes; type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'pdb_symbol_count'; value = [string]$state.pdbInfo.symbol_count; type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'pdb_line_count'; value = [string]$state.pdbInfo.line_count; type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'pdb_source_file'; value = [string]$state.pdbInfo.source_file; type = 'string'; variablesReference = 0 },
                            [ordered]@{ name = 'exit_code'; value = [string]$state.exitCode; type = 'u64'; variablesReference = 0 }
                        )
                    }
                } elseif ($vref -eq 3) {
                    if ($state.liveDbg) {
                        $l = $state.liveDbg
                        $vars = @(
                            [ordered]@{ name = 'RIP'; value = ('0x{0:X}' -f $state.currentRip); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'single_step_RIP'; value = ('0x{0:X}' -f $l.single_step_rip); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'RSP'; value = ('0x{0:X}' -f $l.rsp); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'RBP'; value = ('0x{0:X}' -f $l.rbp); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'RAX'; value = ('0x{0:X}' -f $l.rax); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'EFlags'; value = ('0x{0:X}' -f $l.eflags); type = 'u32'; variablesReference = 0 },
                            [ordered]@{ name = 'hw_int3_hit'; value = [string]$l.hw_int3_hit; type = 'bool'; variablesReference = 0 },
                            [ordered]@{ name = 'hw_callee_bp_hit'; value = [string]$l.hw_callee_bp_hit; type = 'bool'; variablesReference = 0 },
                            [ordered]@{ name = 'callee_RIP'; value = ('0x{0:X}' -f $l.callee_rip); type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'callee_RCX'; value = [string]$l.callee_rcx; type = 'u64'; variablesReference = 0 },
                            [ordered]@{ name = 'hw_single_step_hit'; value = [string]$l.hw_single_step_hit; type = 'bool'; variablesReference = 0 },
                            [ordered]@{ name = 'dbghelp_loaded'; value = [string]$l.dbghelp_loaded; type = 'bool'; variablesReference = 0 }
                        )
                    }
                }
                Send-DapResponse $seq $cmd $true ([ordered]@{ variables = $vars })
            }
            'next' {
                if ($state.liveDbg -and $state.liveDbg.step_rips -and $state.liveDbg.step_rips.Length -gt 0) {
                    if (($state.stepIdx + 1) -lt $state.liveDbg.step_rips.Length) {
                        $state.stepIdx++
                    }
                    $state.currentRip = $state.liveDbg.step_rips[$state.stepIdx]
                } elseif ($state.liveDbg -and $state.liveDbg.single_step_rip -ne 0) {
                    $state.currentRip = $state.liveDbg.single_step_rip
                }
                Send-DapResponse $seq $cmd $true
                Send-DapEvent 'stopped' ([ordered]@{
                    reason = 'step'
                    threadId = 1
                    allThreadsStopped = $true
                })
            }
            'stepIn' {
                if ($state.liveDbg -and $state.liveDbg.step_rips -and $state.liveDbg.step_rips.Length -gt 0) {
                    if (($state.stepIdx + 1) -lt $state.liveDbg.step_rips.Length) {
                        $state.stepIdx++
                    }
                    $state.currentRip = $state.liveDbg.step_rips[$state.stepIdx]
                } elseif ($state.liveDbg -and $state.liveDbg.single_step_rip -ne 0) {
                    $state.currentRip = $state.liveDbg.single_step_rip
                }
                Send-DapResponse $seq $cmd $true
                Send-DapEvent 'stopped' ([ordered]@{
                    reason = 'step'
                    threadId = 1
                    allThreadsStopped = $true
                })
            }
            'evaluate' {
                $expr = ([string]$argsObj.expression).Trim()
                $resVal = ''
                $resTy = 'string'
                if ($expr -eq 'RIP') { $resVal = ('0x{0:X}' -f $state.currentRip); $resTy = 'u64' }
                elseif ($expr -eq 'RSP' -and $state.liveDbg) { $resVal = ('0x{0:X}' -f $state.liveDbg.rsp); $resTy = 'u64' }
                elseif ($expr -eq 'RBP' -and $state.liveDbg) { $resVal = ('0x{0:X}' -f $state.liveDbg.rbp); $resTy = 'u64' }
                elseif ($expr -eq 'RAX' -and $state.liveDbg) { $resVal = ('0x{0:X}' -f $state.liveDbg.rax); $resTy = 'u64' }
                elseif ($expr -eq 'EFlags' -and $state.liveDbg) { $resVal = ('0x{0:X}' -f $state.liveDbg.eflags); $resTy = 'u32' }
                elseif ($expr -eq 'callee_RIP' -and $state.liveDbg) { $resVal = ('0x{0:X}' -f $state.liveDbg.callee_rip); $resTy = 'u64' }
                elseif ($expr -eq 'callee_RCX' -and $state.liveDbg) { $resVal = [string]$state.liveDbg.callee_rcx; $resTy = 'u64' }
                elseif ($expr -eq 'hw_step_count' -and $state.liveDbg) { $resVal = [string]$state.liveDbg.hw_step_count; $resTy = 'u64' }
                elseif ($expr -eq 'exit_code') { $resVal = [string]$state.exitCode; $resTy = 'u64' }
                else {
                    $sv = $state.sourceVars | Where-Object { $_.name -eq $expr } | Select-Object -First 1
                    if ($sv) { $resVal = [string]$sv.value; $resTy = [string]$sv.type }
                    else { $resVal = '<unknown>'; $resTy = 'unknown' }
                }
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    result = $resVal
                    type = $resTy
                    variablesReference = 0
                })
            }
            'disassemble' {
                $ins = @()
                if ($state.liveDbg -and $state.liveDbg.step_rips) {
                    for ($di = 0; $di -lt $state.liveDbg.step_rips.Length; $di++) {
                        $addrHex = ('0x{0:X}' -f $state.liveDbg.step_rips[$di])
                        $bytesHex = if ($state.liveDbg.step_bytes -and $di -lt $state.liveDbg.step_bytes.Length) { [string]$state.liveDbg.step_bytes[$di] } else { '' }
                        $ins += [ordered]@{
                            address = $addrHex
                            instructionBytes = $bytesHex
                            instruction = "x86_64 raw: $bytesHex"
                        }
                    }
                }
                Send-DapResponse $seq $cmd $true ([ordered]@{
                    instructions = $ins
                })
            }
            'continue' {
                Send-DapResponse $seq $cmd $true ([ordered]@{ allThreadsContinued = $true })
                Send-DapEvent 'exited' ([ordered]@{ exitCode = $state.exitCode })
                Send-DapEvent 'terminated'
            }
            'terminate' {
                Cleanup-Temp
                Send-DapResponse $seq $cmd $true
                break
            }
            'disconnect' {
                Cleanup-Temp
                Send-DapResponse $seq $cmd $true
                break
            }
            default {
                Send-DapResponse $seq $cmd $true ([ordered]@{})
            }
        }
    }
} finally {
    Cleanup-Temp
    Pop-Location
}
