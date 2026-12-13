#!/usr/bin/env bash
# Builds the Free Pascal 3.2.4 arm-embedded cross compiler for the PS Vita.
# Recipe from drl-vita (fpc-toolchain/Dockerfile): FPC release_3_2_4 + drl-vita's fpc-vita.patch,
# plus our port/fpc/fpc-vita-tthread.patch (real TThread on the embedded RTL).
# The drl-vita patch is downloaded at build time, it is not part of this repository.
#   FPC_VITA=/opt/fpc-vita scripts/build-fpc.sh     (needs a host fpc 3.2.x and VitaSDK in PATH)
set -euo pipefail

FPC_COMMIT=66940ee65006538dba16b4c584d3cfb1cc08985e   # release_3_2_4
DRL_COMMIT=f9427bee37c1abac103eb853b50a93f77ac11fa0   # github.com/xob0t/drl-vita

root=$(cd "$(dirname "$0")/.." && pwd)
prefix=${FPC_VITA:-/opt/fpc-vita}
src=$prefix/src

rm -rf "$src"
mkdir -p "$src"
git -C "$src" init -q
git -C "$src" remote add origin https://gitlab.com/freepascal.org/fpc/source.git
git -C "$src" fetch -q --depth 1 origin "$FPC_COMMIT"
git -C "$src" checkout -q FETCH_HEAD

curl -fsSL "https://raw.githubusercontent.com/xob0t/drl-vita/$DRL_COMMIT/fpc-toolchain/fpc-vita.patch" \
  -o "$prefix/fpc-vita.patch"
git -C "$src" apply "$prefix/fpc-vita.patch"
git -C "$src" apply "$root/port/fpc/fpc-vita-tthread.patch"

opts=(OS_TARGET=embedded CPU_TARGET=arm SUBARCH=armv7a
      "CROSSOPT=-CpARMV7A -CfVFPV3 -CaEABIHF -OoFASTMATH"
      BINUTILSPREFIX=arm-vita-eabi- CROSSBINDIR="$VITASDK/bin")
cd "$src"
make -j"$(nproc)" FPC="$(command -v fpc)" all "${opts[@]}"
make FPC="$(command -v fpc)" crossinstall "${opts[@]}" INSTALL_PREFIX="$prefix"
echo "FPC for Vita installed in $prefix"
