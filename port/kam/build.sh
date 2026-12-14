#!/usr/bin/env bash
# Linux version of build.ps1 (used by CI). Builds port/kam/out/kamvita.vpk (TITLE_ID KAMR00001).
# Needs: VitaSDK in PATH, the Vita FPC from scripts/build-fpc.sh, sources from scripts/fetch-deps.sh.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
kam=$root/ref/kam-remake-android
rt=$root/port/rt
laz=$root/ref/lazarus/components/lazutils
out=$here/out
units=$out/units
prefix=${FPC_VITA:-/opt/fpc-vita}
fpc=$(find "$prefix" -name ppcrossarm -type f -o -name ppcrossarm -type l | head -n 1)
rtl=$(dirname "$(find "$prefix" -path '*/units/arm-embedded/rtl/system.ppu' | head -n 1)")/..
pkgs=$prefix/src/packages
mkdir -p "$units"

cpu=(-Tembedded -Parm -Cparmv7a -CfVFPV3 -CaEABIHF -OoFASTMATH -O2 -XParm-vita-eabi-)
pkgdirs=(rtl-objpas/src/inc rtl-objpas/src/common rtl-generics/src rtl-generics/src/inc
         fcl-base/src fcl-json/src fcl-xml/src hash/src paszlib/src regexpr/src
         fcl-image/src rtl-extra/src/inc)

# FPC package units, precompiled WITHOUT UNIX (see build.ps1).
pkgfu=(-Fu"$rt" -Fu"$rtl/rtl" -Fu"$rtl/rtl-extra" -Fu"$pkgs/../rtl/objpas" -Fi"$pkgs/../rtl/objpas")
for p in "${pkgdirs[@]}"; do [ -d "$pkgs/$p" ] && pkgfu+=(-Fu"$pkgs/$p" -Fi"$pkgs/$p"); done
if [ ! -f "$units/fpcpkgs_all.ppu" ]; then
  cat > "$units/fpcpkgs_all.pas" <<'EOF'
unit fpcpkgs_all;
interface
uses StrUtils, DateUtils, Variants, VarUtils, Generics.Collections, Generics.Defaults,
  Contnrs, SyncObjs, base64, md5, crc, sha1, Rtti, System.TimeSpan,
  Character, fpjson, jsonparser, jsonscanner, DOM, XMLRead, XMLWrite, RegExpr,
  zbase, paszlib, zstream, Zipper, FPImage, FPReadPNG, FPWritePNG;
implementation
end.
EOF
  "$fpc" "${cpu[@]}" -MObjFPC -Sh -dVITA "${pkgfu[@]}" -Cn -FU"$units" -vewn "$units/fpcpkgs_all.pas"
fi

# LazUtils, with UNIX defined (BaseUnix/Unix shims).
if [ ! -f "$units/lazutils_all.ppu" ]; then
  cat > "$units/lazutils_all.pas" <<'EOF'
unit lazutils_all;
interface
uses LazUTF8, LConvEncoding, LazFileUtils, FileUtil, Laz2_DOM, Laz2_XMLRead, Laz2_XMLWrite;
implementation
end.
EOF
  lfu=(-Fu"$here/shims" -Fu"$rt" -Fu"$laz" -Fi"$laz" -Fu"$rtl/rtl")
  for p in rtl-objpas/src/inc rtl-objpas/src/common fcl-base/src fcl-xml/src fcl-json/src; do
    lfu+=(-Fu"$pkgs/$p" -Fi"$pkgs/$p")
  done
  "$fpc" "${cpu[@]}" -MObjFPC -Scghi -dUNIX -dVITA "${lfu[@]}" -Cn -FU"$units" -vewn "$units/lazutils_all.pas"
fi

# Engine unit paths: every folder under src/ except desktop-only ones.
fu=(-Fu"$here" -Fi"$here" -Fu"$here/net" -Fu"$here/shims" -Fi"$here/shims" -Fu"$rt" -Fi"$kam"
    -Fu"$kam/android/pascal" -Fu"$units" -Fu"$laz" -Fi"$laz" -Fu"$rtl/rtl" -Fu"$rtl/rtl-extra")
while IFS= read -r d; do
  rel=${d#"$kam/src"}; rel=${rel#/}
  case "$rel/" in
    forms/*|unused/*|ext/Virtual-TreeView/*|ext/BGRABitmap/*|"ext/Overbyte ICS 8/"*|ext/LazarusOpenGL/*|ext/pascalscript_submodule/*) continue ;;
  esac
  fu+=(-Fu"$d" -Fi"$d")
done < <(find "$kam/src" -type d)
fu+=(-Fu"$kam/src/ext/pascalscript_submodule/Source" -Fi"$kam/src/ext/pascalscript_submodule/Source")
for p in "${pkgdirs[@]}"; do [ -d "$pkgs/$p" ] && fu+=(-Fu"$pkgs/$p" -Fi"$pkgs/$p"); done

defs=(-dUNIX -dANDROID -dANDROID_PORT -dVITA -dDBG_SKIP_SECURE_AUTH -dNO_MULTIPLAYER_UI)
"$fpc" "${cpu[@]}" -MDelphi -Sh -Sa -Sc "${defs[@]}" "${fu[@]}" -Cn -FE"$out" -FU"$units" -vewn \
  -vm5023,5024,5025,5026,5027,5028,5057,5058,5059,5060,5089,5090,5091,5092,5093,6058,3123,3124,4055,4056,4079,4080,4081,4082,5036,5037,4035,4105,4104 \
  "$here/kamvita.lpr"

objs=("$units"/*.o)
for o in "$rtl"/rtl/*.o; do [ "$(basename "$o")" != allwinner_a20.o ] && objs+=("$o"); done
for o in "$rtl"/rtl-extra/*.o; do [ -f "$o" ] && objs+=("$o"); done

for c in "$rt/vitahost.c" "$here/vitamain.c" "$here/bass_vita.c" "$here/gl_thunks.S"; do
  b=$(basename "$c")
  arm-vita-eabi-gcc -c -O2 -Wall -Wno-unused-function -I"$root/ref/minimp3" -o "$out/${b%.*}.o" "$c"
done
arm-vita-eabi-gcc -Wl,-q -Wl,--gc-sections -Wl,--defsym=__sce_headroom=0x10000 -o "$out/kamvita.elf" \
  "$out/vitahost.o" "$out/vitamain.o" "$out/bass_vita.o" "$out/gl_thunks.o" "${objs[@]}" \
  -lopenal -lvorbisfile -lvorbis -logg \
  -lvitaGL -lvitashark -lSceShaccCgExt -lmathneon -ltaihen_stub -lSceShaccCg_stub -lSceKernelDmacMgr_stub \
  -lSceGxm_stub -lSceDisplay_stub -lSceSysmodule_stub -lSceCommonDialog_stub -lSceAppMgr_stub -lSceTouch_stub \
  -lSceCtrl_stub -lSceAudio_stub -lSceAudioIn_stub -lstdc++ \
  -lpthread -lScePower_stub -lSceRtc_stub -lSceLibKernel_stub -lSceKernelThreadMgr_stub -lz -lm -lc

vita-elf-create "$out/kamvita.elf" "$out/kamvita.velf"
vita-make-fself -s "$out/kamvita.velf" "$out/eboot.bin"
vita-mksfoex -s TITLE_ID=KAMR00001 -d ATTRIBUTE2=12 "KaM Remake" "$out/param.sfo"
s=$here/sce_sys
vita-pack-vpk -s "$out/param.sfo" -b "$out/eboot.bin" \
  -a "$s/icon0.png=sce_sys/icon0.png" \
  -a "$s/livearea/contents/bg.png=sce_sys/livearea/contents/bg.png" \
  -a "$s/livearea/contents/startup.png=sce_sys/livearea/contents/startup.png" \
  -a "$s/livearea/contents/template.xml=sce_sys/livearea/contents/template.xml" \
  -a "$here/splash.z=splash.z" \
  "$out/kamvita.vpk"
echo "OK -> $out/kamvita.vpk"
