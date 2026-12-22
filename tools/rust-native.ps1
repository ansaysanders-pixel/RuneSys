# Compile a trusted r4 rust project. Cargo build scripts and proc macros can execute code.
[CmdletBinding()]
param(
    [string]$Manifest='interop/rust-native/Cargo.toml',
    [string]$Source='',
    [string]$Compiler='.\runec.exe',
    [string]$TargetDirectory='bootstrap/out/rust-native',
    [string[]]$Features=@(),
    [switch]$NoDefaultFeatures,
    [switch]$Fetch,
    [switch]$Release
)
$ErrorActionPreference='Stop'
$priorCompiler=$env:RUNEC
$priorSource=$env:RUNE_APP
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $env:RUNEC=(Resolve-Path -LiteralPath $Compiler).Path
    $env:RUNE_APP=if($Source){(Resolve-Path -LiteralPath $Source).Path}else{$null}
    $arguments=@('build','--manifest-path',(Resolve-Path -LiteralPath $Manifest).Path,
        '--target-dir',$TargetDirectory,'--locked','--message-format=json','-j','5')
    if(!$Fetch){$arguments+='--offline'}
    if($Release){$arguments+='--release'}
    if($NoDefaultFeatures){$arguments+='--no-default-features'}
    if($Features.Count){$arguments+=@('--features',($Features -join ','))}
    $errors=@()
    $bin=$null
    # Keep stdout as structured Cargo events and preserve Cargo's own stderr.
    & cargo @arguments | ForEach-Object {
        $event=ConvertFrom-Json -InputObject $_
        if($event.reason -eq 'compiler-artifact' -and $event.executable -and
           $event.target.kind -contains 'bin'){$bin=$event.executable}
        if($event.reason -eq 'compiler-message' -and $event.message.level -eq 'error'){
            $diag=$event.message
            $span=$diag.spans | Where-Object is_primary | Select-Object -First 1
            $location=$span.file_name
            if($location -and (Split-Path $location -Leaf) -eq 'program.rs'){
                $map=[IO.Path]::ChangeExtension($location,'source')
                if(Test-Path -LiteralPath $map){$location=[IO.File]::ReadAllText($map)}
            }
            $errors+=("{0}:{1} {2} {3}`n{4}" -f $location,$span.line_start,$diag.code.code,$diag.message,$diag.rendered)
        }
    }
    if($LASTEXITCODE -or !$bin){
        if($errors.Count){throw ($errors -join "`n")}
        throw "Cargo build failed or did not produce a binary (exit $LASTEXITCODE)"
    }
    [pscustomobject]@{binary=$bin;compiler=$env:RUNEC;offline=!$Fetch;release=[bool]$Release}
} finally {
    $env:RUNEC=$priorCompiler
    $env:RUNE_APP=$priorSource
    Pop-Location
}
