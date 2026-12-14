# Builds KaM Remake for the PS Vita (TITLE_ID KAMR00001).
# Engine source: ref/kam-remake-android (KaM r16397 + Android changes).
#   .\build.ps1            full build
#   .\build.ps1 -Compile   stop after the Pascal compile (for fixing errors)
param([switch]$Compile)
$ErrorActionPreference = "Stop"
$env:Path = "C:\vitasdk\bin;$env:Path"

$here  = $PSScriptRoot
$root  = Resolve-Path "$here\..\.."
$kam   = "$root\ref\kam-remake-android"
$rt    = "$root\port\rt"
$out   = "$here\out"
$units = "$out\units"
$fpc   = "C:\fpc-vita\install324\bin\i386-win32\ppcrossarm.exe"
$rtl   = "C:\fpc-vita\install324\units\arm-embedded"
$pkgs  = "C:\fpc-vita\src324\packages"

New-Item -ItemType Directory -Force $units | Out-Null

# Unit/include paths: like android/build_native.sh, minus desktop-only folders.
$skip = 'forms', 'unused', 'ext\Virtual-TreeView', 'ext\BGRABitmap', 'ext\Overbyte ICS 8',
        'ext\LazarusOpenGL', 'ext\pascalscript_submodule'
$paths = @("$kam\src") + @(Get-ChildItem "$kam\src" -Recurse -Directory | ForEach-Object FullName | Where-Object {
    $rel = $_.Substring("$kam\src\".Length)
    -not ($skip | Where-Object { $rel -eq $_ -or $rel.StartsWith("$_\") })
})
$paths += "$kam\src\ext\pascalscript_submodule\Source"

# shims/: LCL replacement units from the Android port (android/pascal/shims) + Vita logger.
$laz   = "$root\ref\lazarus\components\lazutils"   # Lazarus 3.0 LazUtils (sparse clone)
# Same output dir as the engine: units shared with LazUtils (contnrs, fpjson, ...) are compiled once.
$lazOut = $units
# net/: networking stubs that replace the LNet backends (same unit names).
$fu = @("-Fu$here", "-Fi$here", "-Fu$here\net", "-Fu$here\shims", "-Fi$here\shims", "-Fu$rt", "-Fi$kam", "-Fu$kam\android\pascal",
        "-Fu$lazOut", "-Fu$laz", "-Fi$laz", "-Fu$rtl\rtl", "-Fu$rtl\rtl-extra")
foreach ($p in $paths) { $fu += "-Fu$p"; $fu += "-Fi$p" }
# Pure-Pascal FPC packages compiled from source (the embedded RTL doesn't ship them).
foreach ($p in 'rtl-objpas\src\inc', 'rtl-objpas\src\common', 'rtl-generics\src', 'rtl-generics\src\inc',
               'fcl-base\src', 'fcl-json\src', 'fcl-xml\src', 'hash\src', 'paszlib\src', 'regexpr\src',
               'fcl-image\src', 'rtl-extra\src\inc') {
    if (Test-Path "$pkgs\$p") { $fu += "-Fu$pkgs\$p"; $fu += "-Fi$pkgs\$p" }
}

$cpu = '-Tembedded', '-Parm', '-Cparmv7a', '-CfVFPV3', '-CaEABIHF', '-OoFASTMATH', '-O2', '-XParm-vita-eabi-'

# FPC package units are precompiled first WITHOUT UNIX (they would pick *nix-only
# code such as time zones); the UNIX-defined steps below then reuse these .ppu files.
$pkgUnits = 'StrUtils', 'DateUtils', 'Variants', 'VarUtils', 'Generics.Collections', 'Generics.Defaults',
            'Contnrs', 'SyncObjs','base64', 'md5', 'crc', 'sha1', 'Rtti', 'System.TimeSpan',
            'Character', 'fpjson', 'jsonparser', 'jsonscanner', 'DOM', 'XMLRead', 'XMLWrite', 'RegExpr',
            'zbase', 'paszlib', 'zstream', 'Zipper', 'FPImage', 'FPReadPNG', 'FPWritePNG'
$pkgfu = @("-Fu$rt", "-Fu$rtl\rtl", "-Fu$rtl\rtl-extra", "-Fu$pkgs\..\rtl\objpas", "-Fi$pkgs\..\rtl\objpas")
foreach ($p in 'rtl-objpas\src\inc', 'rtl-objpas\src\common', 'rtl-generics\src', 'rtl-generics\src\inc',
               'fcl-base\src', 'fcl-json\src', 'fcl-xml\src', 'hash\src', 'paszlib\src', 'regexpr\src',
               'fcl-image\src', 'rtl-extra\src\inc') {
    if (Test-Path "$pkgs\$p") { $pkgfu += "-Fu$pkgs\$p"; $pkgfu += "-Fi$pkgs\$p" }
}
New-Item -ItemType Directory -Force $units | Out-Null
if (-not (Test-Path "$units\fpcpkgs_all.ppu")) {
    Set-Content "$units\fpcpkgs_all.pas" "unit fpcpkgs_all;`ninterface`nuses $($pkgUnits -join ', ');`nimplementation`nend."
    & $fpc @cpu -MObjFPC -Sh -dVITA @pkgfu -Cn "-FU$units" -vewn "$units\fpcpkgs_all.pas"
    if ($LASTEXITCODE) { throw "fpc packages failed" }
}

# LazUtils is precompiled on its own (like android/build_lazutils.sh) with UNIX
# defined, so it takes its *nix code paths through the BaseUnix/Unix shims.
New-Item -ItemType Directory -Force $lazOut | Out-Null
if (-not (Test-Path "$lazOut\lazutils_all.ppu")) {
    Set-Content "$lazOut\lazutils_all.pas" "unit lazutils_all;`ninterface`nuses LazUTF8, LConvEncoding, LazFileUtils, FileUtil, Laz2_DOM, Laz2_XMLRead, Laz2_XMLWrite;`nimplementation`nend."
    $lfu = @("-Fu$here\shims", "-Fu$rt", "-Fu$laz", "-Fi$laz", "-Fu$rtl\rtl")
    foreach ($p in 'rtl-objpas\src\inc', 'rtl-objpas\src\common', 'fcl-base\src', 'fcl-xml\src', 'fcl-json\src') { $lfu += "-Fu$pkgs\$p"; $lfu += "-Fi$pkgs\$p" }
    & $fpc @cpu -MObjFPC -Scghi -dUNIX -dVITA @lfu -Cn "-FU$lazOut" -vewn "$lazOut\lazutils_all.pas"
    if ($LASTEXITCODE) { throw "lazutils failed" }
}

# UNIX + ANDROID: the engine takes the Android port's code paths (the Android target defines both).
$defs = '-dUNIX', '-dANDROID', '-dANDROID_PORT', '-dVITA', '-dDBG_SKIP_SECURE_AUTH', '-dNO_MULTIPLAYER_UI'

& $fpc @cpu -MDelphi -Sh -Sa -Sc @defs @fu -Cn "-FE$out" "-FU$units" -vewn `
    "-vm5023,5024,5025,5026,5027,5028,5057,5058,5059,5060,5089,5090,5091,5092,5093,6058,3123,3124,4055,4056,4079,4080,4081,4082,5036,5037,4035,4105,4104" `
    "$here\kamvita.lpr"
if ($LASTEXITCODE) { throw "fpc failed" }
if ($Compile) { Write-Host "compile OK"; exit 0 }

$objs  = @(Get-ChildItem "$units\*.o" | ForEach-Object FullName)
$objs += @(Get-ChildItem "$rtl\rtl\*.o" | Where-Object Name -ne "allwinner_a20.o" | ForEach-Object FullName)
$objs += @(Get-ChildItem "$rtl\rtl-extra\*.o" -ErrorAction SilentlyContinue | ForEach-Object FullName)

foreach ($c in "$rt\vitahost.c", "$here\vitamain.c", "$here\bass_vita.c", "$here\gl_thunks.S") {
    arm-vita-eabi-gcc -c -O2 -Wall -Wno-unused-function "-I$root\ref\minimp3" -o "$out\$([IO.Path]::GetFileNameWithoutExtension($c)).o" $c
    if ($LASTEXITCODE) { throw "cc failed: $c" }
}
arm-vita-eabi-gcc "-Wl,-q" "-Wl,--gc-sections" "-Wl,--defsym=__sce_headroom=0x10000" -o "$out\kamvita.elf" "$out\vitahost.o" "$out\vitamain.o" "$out\bass_vita.o" "$out\gl_thunks.o" @objs `
    -lopenal -lvorbisfile -lvorbis -logg `
    -lvitaGL -lvitashark -lSceShaccCgExt -lmathneon -ltaihen_stub -lSceShaccCg_stub -lSceKernelDmacMgr_stub `
    -lSceGxm_stub -lSceDisplay_stub -lSceSysmodule_stub -lSceCommonDialog_stub -lSceAppMgr_stub -lSceTouch_stub -lSceCtrl_stub -lSceAudio_stub -lSceAudioIn_stub -lstdc++ `
    -lpthread -lScePower_stub -lSceRtc_stub -lSceLibKernel_stub -lSceKernelThreadMgr_stub -lz -lm -lc
if ($LASTEXITCODE) { throw "link failed" }

vita-elf-create "$out\kamvita.elf" "$out\kamvita.velf"
vita-make-fself -s "$out\kamvita.velf" "$out\eboot.bin"
vita-mksfoex -s TITLE_ID=KAMR00001 -d ATTRIBUTE2=12 "KaM Remake" "$out\param.sfo"
$s = "$here\sce_sys"
vita-pack-vpk -s "$out\param.sfo" -b "$out\eboot.bin" `
    -a "$s\icon0.png=sce_sys/icon0.png" `
    -a "$s\livearea\contents\bg.png=sce_sys/livearea/contents/bg.png" `
    -a "$s\livearea\contents\startup.png=sce_sys/livearea/contents/startup.png" `
    -a "$s\livearea\contents\template.xml=sce_sys/livearea/contents/template.xml" `
    -a "$here\splash.z=splash.z" `
    "$out\kamvita.vpk"
Write-Host "OK -> $out\kamvita.vpk"
