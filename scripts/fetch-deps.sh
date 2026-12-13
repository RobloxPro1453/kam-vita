#!/usr/bin/env bash
# Downloads the engine sources into ref/ at pinned commits and applies our patches.
# Nothing downloaded here is game data: the game data comes from your own copy of the game.
set -euo pipefail

KAM_COMMIT=e81c3b765a13d730140c26159eab4506499d44e6     # github.com/Vadim170/kam-remake-android (AGPL-3.0)
PS_COMMIT=ce8590dd7b9cf48fd0e446731989603e09e239b8      # github.com/reyandme/pascalscript
LAZ_COMMIT=f771d54e4a3a6e35697e662aa2e0b954762b56cb     # Lazarus 3.0 fixes (components/lazutils only)
MP3_COMMIT=ea99364f61c14656440e8d77e9c233ccf3124633     # github.com/lieff/minimp3 (CC0)

root=$(cd "$(dirname "$0")/.." && pwd)
ref=$root/ref
patches=$root/port/kam/patches
mkdir -p "$ref"

# fetch <url> <commit> <dir>: shallow checkout of one commit
fetch() {
  rm -rf "$3"
  mkdir -p "$3"
  git -C "$3" init -q
  git -C "$3" config core.autocrlf false   # same bytes on Windows and Linux, the patches expect them
  git -C "$3" remote add origin "$1"
  git -C "$3" fetch -q --depth 1 origin "$2"
  git -C "$3" checkout -q FETCH_HEAD
}

fetch https://github.com/Vadim170/kam-remake-android.git "$KAM_COMMIT" "$ref/kam-remake-android"
ps=$ref/kam-remake-android/src/ext/pascalscript_submodule
fetch https://github.com/reyandme/pascalscript.git "$PS_COMMIT" "$ps"
fetch https://github.com/lieff/minimp3.git "$MP3_COMMIT" "$ref/minimp3"

rm -rf "$ref/lazarus"
mkdir -p "$ref/lazarus"
curl -fsSL "https://gitlab.com/freepascal.org/lazarus/lazarus/-/archive/$LAZ_COMMIT/lazarus.tar.gz?path=components/lazutils" \
  | tar -xz -C "$ref/lazarus" --strip-components=1

git -C "$ref/kam-remake-android" apply "$patches/kam-vita.patch"
git -C "$ps" apply "$ref/kam-remake-android/android/toolchain/patches/pascalscript-aarch64.patch"
git -C "$ps" apply "$patches/pascalscript-vita.patch"
(cd "$ref/lazarus" && patch -p1 < "$patches/lazutils-vita.patch")
echo "sources ready in $ref"
