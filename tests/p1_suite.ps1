param([string]$Compiler='.\runec.exe')
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir = 'bootstrap/out/p1-' + [guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory -Path $dir | Out-Null
    $stats = @{ native=0; negative=0; proof=0; image=0 }

    function Test-Run($src, $want, [string[]]$flags=@('--allow-cap=ffi'), [string]$expectOut=$null) {
        $exe = "$dir/r$($stats.native).exe"
        $out = & $Compiler build $src -o $exe @flags | ConvertFrom-Json
        if ($LASTEXITCODE -or !$out.built) {
            throw "BUILD FAILED for $src ($($flags -join ' ')): $($out | ConvertTo-Json -Compress)"
        }
        if ($null -ne $expectOut) {
            $stdout = (& ".\$exe") -join "`n"
            $exit = $LASTEXITCODE
            if ($exit -ne $want -or $stdout.Trim() -ne $expectOut) {
                throw "MISMATCH for $src ($($flags -join ' ')): exit=$exit stdout='$stdout' want=$want/'$expectOut'"
            }
        } else {
            $p = Start-Process -FilePath ".\$exe" -PassThru -WindowStyle Hidden
            if (!$p.WaitForExit(10000)) { $p.Kill(); throw "TIMEOUT: $src" }
            if ($p.ExitCode -ne $want) { throw "WRONG EXIT for $src ($($flags -join ' ')): got $($p.ExitCode), want $want" }
        }
        $stats.native++
    }

    function Test-Refusal($text, $code, $cmd='check') {
        $path = "$dir/neg.rn"
        Set-Content -LiteralPath $path -Value $text -Encoding ascii
        $raw = & $Compiler $cmd $path --allow-cap=ffi
        $r = $raw | ConvertFrom-Json
        if (!$LASTEXITCODE -or $r.ok -or $r.err.code -ne $code) {
            throw "$cmd expected $code, got '$raw' for: $text"
        }
        $stats.negative++
    }

    # 1. All new atomic ops (aload/astore/axsub/aand/aor/axor/apause/asfence/alfence) + 4-thread stress
    $atomSrc = @'
r4 named cap[ffi] ext[kernel32.dll:CreateThread,WaitForSingleObject,CloseHandle]
u:u
z=lit[0] one=lit[1] n=lit[50000]
i=cell(z)
loop
  ii=load(i) more=lt(ii,n) brf(more)
  old=axadd(0,one)
  ni=add(ii,one) store(i,ni)
end
ret(z) lit[0]
:u
z=lit[0] one=lit[1] four=lit[4] l8=lit[8] l16=lit[16] l32=lit[32] l100=lit[100] l30=lit[30] l15=lit[15] l240=lit[240] l200k=lit[200000] l50=lit[50] inf=lit[4294967295]
e1=lit[1] e2=lit[2] e3=lit[3] e4=lit[4] e5=lit[5] e6=lit[6] e7=lit[7] e8=lit[8] e9=lit[9]
buf=mnew(l16) p=mptr(buf)
s0=astore(p,l100) v1=aload(p) k1=eq(v1,l100) nk1=not(k1) if(nk1) ret(e1) end
o2=axsub(p,l50) v2=aload(p) k2=eq(v2,l50) nk2=not(k2) if(nk2) ret(e2) end
k2b=eq(o2,l100) nk2b=not(k2b) if(nk2b) ret(e3) end
s3=astore(p,l240)
o3=aand(p,l30) v3=aload(p) l16e=lit[16] k3=eq(v3,l16e) nk3=not(k3) if(nk3) ret(e4) end
o4=aor(p,l15) v4=aload(p) l31=lit[31] k4=eq(v4,l31) nk4=not(k4) if(nk4) ret(e5) end
o5=axor(p,l15) v5=aload(p) k5=eq(v5,l16e) nk5=not(k5) if(nk5) ret(e6) end
apause asfence alfence mfence
s6=astore(p,z)
fp=fnptr(0)
tbuf=mnew(l32) tp=mptr(tbuf)
i=cell(z)
loop
  ii=load(i) more=lt(ii,four) brf(more)
  th=xcall(0,z,z,fp,p,z,z)
  bad=eq(th,z) if(bad) ret(e7) end
  off=mul(ii,l8) dst=add(tp,off) pwq(dst,th)
  ni=add(ii,one) store(i,ni)
end
j=cell(z)
loop
  jj=load(j) mj=lt(jj,four) brf(mj)
  off2=mul(jj,l8) src2=add(tp,off2) th2=prq(src2)
  w=xcall(1,th2,inf) c=xcall(2,th2)
  nj=add(jj,one) store(j,nj)
end
tot=aload(p)
k9=eq(tot,l200k) nk9=not(k9) if(nk9) ret(e9) end
mfree(tbuf) mfree(buf)
lit[0]
'@
    Set-Content "$dir/atomics.rn" $atomSrc -Encoding ascii

    # 2. New AVX2 f64 primitives: ymulpd, ysqrtpd, ybcastd
    $avxSrc = @'
r4 named cap[ffi]
:u
z=lit[0] one=lit[1] two=lit[2] three=lit[3] four=lit[4] nine=lit[9] l32=lit[32] l18=lit[18]
e1=lit[1] e2=lit[2] e3=lit[3]
f2=utof(two) f3=utof(three) f9=utof(nine)
ba=mnew(l32) bb=mnew(l32) bd=mnew(l32)
msetlen(ba,l32) msetlen(bb,l32) msetlen(bd,l32)
pa=mptr(ba) pb=mptr(bb) pd=mptr(bd)
ybcastd(pa,f9)
ysqrtpd(pb,pa)
g1=mgetfd(bb,three) v1=ftou(g1) k1=eq(v1,three) nk1=not(k1) if(nk1) ret(e1) end
ybcastd(pa,f2)
ymulpd(pd,pa,pb)
g2=mgetfd(bd,two) v2=ftou(g2) l6=lit[6] k2=eq(v2,l6) nk2=not(k2) if(nk2) ret(e2) end
ybcastd(pa,f3)
ymulpd(pd,pa,pd)
g3=mgetfd(bd,z) v3=ftou(g3) k3=eq(v3,l18) nk3=not(k3) if(nk3) ret(e3) end
mfree(ba) mfree(bb) mfree(bd)
lit[0]
'@
    Set-Content "$dir/avx_p1.rn" $avxSrc -Encoding ascii

    # 3. region[nll] + atomic_ops proof JSON check
    $regAtomSrc = @'
r4 named region[nll]
:u
z=lit[0] l8=lit[8] l42=lit[42]
buf=mnew(l8) msetlen(buf,l8)
p=mptr(buf)
s0=astore(p,l42)
v0=aload(p)
apause
asfence
alfence
mfence
mfree(buf)
sub(v0,l42)
'@
    Set-Content "$dir/reg_atom.rn" $regAtomSrc -Encoding ascii

    # Run all new P1 tests + existing async/unwind/hm_infer examples under default & --opt
    foreach ($mode in @('default','opt')) {
        $fl = @('--allow-cap=ffi')
        if ($mode -eq 'opt') { $fl += '--opt' }
        Test-Run "$dir/atomics.rn" 0 $fl
        Test-Run "$dir/avx_p1.rn" 0 $fl
        Test-Run "$dir/reg_atom.rn" 0 $fl

        $fio = @('--allow-cap=io,ffi')
        if ($mode -eq 'opt') { $fio += '--opt' }
        Test-Run 'examples/r4_p6_iocp_async.rn' 0 $fio 'R4_P6_IOCP_OK'
        Test-Run 'examples/r4_p7_async_sm.rn' 0 $fio 'R4_P7_ASYNC_SM_OK'
        Test-Run 'examples/r4_p7_panic_unwind_drop.rn' 0 $fio 'D2|D1|CATCH=77|D1|OK=42|D2|NEST=33|D1|R4_P7_UNWIND_OK'
        Test-Run 'examples/r4_p8_hm_infer.rn' 0 $fio 'R4_P8_HM_INFER_OK'
    }

    # Check region[nll] + atomic_ops proof report
    $prRaw = & $Compiler prove "$dir/reg_atom.rn" --allow-cap=ffi
    $pr = $prRaw | ConvertFrom-Json
    if ($LASTEXITCODE -or $pr.status -ne 'PROVED' -or !$pr.nll -or $pr.atomic_ops -lt 6) {
        throw "Expected PROVED with nll:true and atomic_ops>=6, got: $prRaw"
    }
    $stats.proof++

    # 4. Bare-metal x86-64 OS kernel (cli/sti/rcr3/inb/outb)
    $kpRaw = & $Compiler prove examples/kernel_os.rn
    $kp = $kpRaw | ConvertFrom-Json
    if ($LASTEXITCODE -or $kp.status -ne 'PROVED' -or $kp.method -ne 'x64-static-layout') {
        throw "kernel_os.rn prove failed: $kpRaw"
    }
    $stats.proof++

    $osSrc = Get-Content examples/kernel_os.rn -Raw
    foreach ($fmt in @('raw','elf','disk')) {
        $fp = "$dir/os_$fmt.rn"
        $fb = "$dir/os_$fmt.bin"
        $osSrc.Replace('entry[1] disk', "entry[1] $fmt") | Set-Content -Encoding ascii $fp
        $bo = & $Compiler build $fp -o $fb | ConvertFrom-Json
        if ($LASTEXITCODE -or !$bo.built) { throw "kernel_os $fmt build failed" }
        $bytes = [IO.File]::ReadAllBytes((Resolve-Path $fb))
        if ($fmt -eq 'raw') {
            # Verify cli (FA), rcr3 (0F 20 D8), sti (FB), outb (EE), inb (EC) are present in raw code!
            $hex = [BitConverter]::ToString($bytes).Replace('-','').ToLowerInvariant()
            foreach ($sig in @('fa31c0','0f20d8','fb31c0','89caee31c0','89c231c0ec')) {
                if (!$hex.Contains($sig)) { throw "Missing privileged opcode $sig in kernel_os raw image" }
            }
        } elseif ($fmt -eq 'elf') {
            if ([BitConverter]::ToUInt32($bytes,0) -ne 1179403647 -or [BitConverter]::ToUInt16($bytes,18) -ne 62) {
                throw "Invalid ELF64 header for kernel_os"
            }
        } elseif ($fmt -eq 'disk') {
            if ($bytes.Length -ne 524288 -or [BitConverter]::ToUInt16($bytes,510) -ne 43605) {
                throw "Invalid BIOS disk image for kernel_os"
            }
        }
        $stats.image++
    }

    # Refuse privileged OS ops on win64!
    Test-Refusal 'r4 named bare[x86_64] layout[4198400,4718592,64,5242880,0] entry[0] win64 :u cli' 'E_BARE_SYNTAX'
    Test-Refusal 'r4 named bare[x86_64] layout[4198400,4718592,64,5242880,0] entry[0] win64 :u p=lit[1016] inb(p)' 'E_BARE_SYNTAX'

    Write-Host "PASS $($stats.native) native runs, $($stats.negative) rejections, $($stats.proof) proofs, $($stats.image) image checks"
} finally {
    Pop-Location
}
