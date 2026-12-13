# Builds the runtime self-test VPK (TITLE_ID KAMR00002).
$ErrorActionPreference = "Stop"
$env:Path = "C:\vitasdk\bin;$env:Path"
$here = $PSScriptRoot
$rt   = Resolve-Path "$here\..\rt"
$out  = "$here\out"
$fpc  = "C:\fpc-vita\install324\bin\i386-win32\ppcrossarm.exe"
$rtl  = "C:\fpc-vita\install324\units\arm-embedded"

Remove-Item -Recurse -Force $out -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $out | Out-Null

& $fpc -Tembedded -Parm -Cparmv7a -CfVFPV3 -CaEABIHF -OoFASTMATH -O2 -XParm-vita-eabi- `
    "-Fu$rtl\rtl" "-Fu$rtl\rtl-extra" "-Fu$rt" "-FuC:\fpc-vita\src324\packages\fcl-base\src" `
    "-FuC:\fpc-vita\src324\packages\rtl-objpas\src\inc" "-FiC:\fpc-vita\src324\packages\rtl-objpas\src\inc" -Cn "-FE$out" "-FU$out" -vewn "$here\rttest.pas"
if ($LASTEXITCODE) { throw "fpc failed" }

$objs  = @(Get-ChildItem "$out\*.o" | ForEach-Object FullName)
$objs += @(Get-ChildItem "$rtl\rtl\*.o" | Where-Object Name -ne "allwinner_a20.o" | ForEach-Object FullName)
$objs += @(Get-ChildItem "$rtl\rtl-extra\*.o" -ErrorAction SilentlyContinue | ForEach-Object FullName)

arm-vita-eabi-gcc -c -O2 -Wall -o "$out\vitahost.o" "$rt\vitahost.c"
if ($LASTEXITCODE) { throw "cc failed" }
arm-vita-eabi-gcc "-Wl,-q" "-Wl,--gc-sections" -o "$out\rttest.elf" "$out\vitahost.o" @objs `
    -lpthread -lSceRtc_stub -lSceLibKernel_stub -lSceKernelThreadMgr_stub -lm -lc
if ($LASTEXITCODE) { throw "link failed" }

vita-elf-create "$out\rttest.elf" "$out\rttest.velf"
vita-make-fself -s "$out\rttest.velf" "$out\eboot.bin"
vita-mksfoex -s TITLE_ID=KAMR00002 "KaM Runtime Test" "$out\param.sfo"
vita-pack-vpk -s "$out\param.sfo" -b "$out\eboot.bin" "$out\rttest.vpk"
Write-Host "OK -> $out\rttest.vpk"
