$ErrorActionPreference = 'Stop'
$env:PATH = 'C:\BuildTools\VC\Tools\MSVC\14.44.35207\bin\Hostx64\x64;C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64;' + $env:PATH
$env:INCLUDE = 'C:\BuildTools\VC\Tools\MSVC\14.44.35207\include;C:\Program Files (x86)\Windows Kits\10\Include\10.0.26100.0\ucrt;C:\Program Files (x86)\Windows Kits\10\Include\10.0.26100.0\um;C:\Program Files (x86)\Windows Kits\10\Include\10.0.26100.0\shared'
$env:LIB = 'C:\BuildTools\VC\Tools\MSVC\14.44.35207\lib\x64;C:\Program Files (x86)\Windows Kits\10\Lib\10.0.26100.0\ucrt\x64;C:\Program Files (x86)\Windows Kits\10\Lib\10.0.26100.0\um\x64'
New-Item -ItemType Directory -Force build\engine | Out-Null
& cl.exe /nologo /O2 /bigobj /EHsc /MT /LD /std:c++17 engine\rune_crate_engine.cpp /Fo:build\engine\rune_crate_engine.obj /Fe:rune_crate_engine.dll /link /DEBUG /IMPLIB:build\engine\rune_crate_engine.lib
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Get-Item rune_crate_engine.dll | Select-Object Name, Length

