# Optional rustc target. Requires a local Rust toolchain and the locked Cargo dependencies.
param([string]$Compiler='.\runec.exe',[string]$TargetDirectory='bootstrap/out/rust-native',
      [switch]$Fetch,[switch]$Loopback,[switch]$WithFailures,[switch]$Release)
$ErrorActionPreference='Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $dir='bootstrap/out/rust_neg_'+[guid]::NewGuid().ToString('N')
    New-Item -ItemType Directory $dir | Out-Null
    $config=@{Compiler=$Compiler;TargetDirectory=$TargetDirectory;Fetch=$Fetch;Release=$Release}
    $rejects=@{}
    function Test-Bad([string]$code,[int]$line,[string[]]$lines) {
        $p="$dir/$code.rn"
        Set-Content -LiteralPath $p -Encoding ascii -Value (@('r4 rust')+$lines)
        try {
            $result=& .\tools\rust-native.ps1 @config -Source $p
        } catch {
            $message=$_.Exception.Message
            if(!$message.Contains(("{0}.rn:{1} {0} " -f $code,$line))){throw}
            $rejects[$code]=$line
            return
        }
        throw "rustc unexpectedly accepted $code"
    }
    $app=& .\tools\rust-native.ps1 @config
    if($WithFailures){
        try {
            Test-Bad E0382 5 @('fn main()','s=String::from("x")','moved=s','do drop(s)','end')
            Test-Bad E0515 4 @("fn bad()->&'static str",'s=String::from("x")','give &s','end','fn main()','end')
            Test-Bad E0117 2 @('impl std::fmt::Display for rune_core::Score','fn fmt(&self,f:&mut std::fmt::Formatter)->std::fmt::Result','give Ok(())','end','end','fn main()','end')
            Test-Bad E0119 6 @('struct Local;','impl From<u8> for Local','do fn from(_:u8)->Self{Local}','end','impl From<u8> for Local','do fn from(_:u8)->Self{Local}','end','fn main()','end')
            Test-Bad E0499 5 @('fn main()','mut s=String::new()','a=&mut s','b=&mut s','do a.push_str(b)','end')
            Test-Bad E0277 4 @('fn main()','v=std::rc::Rc::new(3)','do std::thread::spawn(move ||drop(v))','end')
            Test-Bad E0425 2 @('@rune_macros::nonzero(missing)','fn guarded(x:u64)','end','fn main()','end')
        } finally {
            $app=& .\tools\rust-native.ps1 @config
        }
    }
    foreach ($n in 1,7,100,10000){
        $score=[long]($n*([long]$n+1)*(2L*$n+1)/6)
        $out=& $app.binary --count $n --offline
        if($LASTEXITCODE -or $out -ne "PASS score=$score Score($score) drops=1 sqlx=ok http=skipped"){throw "unexpected result $n $out"}
    }
    if($Loopback){
        $out=& $app.binary --count 100
        if($LASTEXITCODE -or $out -ne 'PASS score=338350 Score(338350) drops=1 sqlx=ok http=ok'){throw "HTTP failure $out"}
    }
    "PASS rust-native runs=4 mapped_rejections=$($rejects.Count) http=$([bool]$Loopback) release=$([bool]$Release)"
} finally {Pop-Location}
