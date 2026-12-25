#!/bin/bash
# Builds and checks TheaAudio.driver. Installs nothing.
set -euo pipefail
cd "$(dirname "$0")"
out=../build/TheaAudio.driver
rm -rf "$out"; mkdir -p "$out/Contents/MacOS"; cp Info.plist "$out/Contents/"
# Lets the app tell when the devices on a Mac need replacing.
plutil -insert TheaSource -string "$(shasum -a 256 TheaAudio.c | cut -c1-16)" "$out/Contents/Info.plist"
flags="-O2 -Wall -Wno-unused-parameter -mmacosx-version-min=14.0 -framework CoreAudio -framework CoreFoundation"
clang $flags -arch arm64 -arch x86_64 -bundle -fvisibility=hidden TheaAudio.c -o "$out/Contents/MacOS/TheaAudio"
# coreaudiod loads drivers as its own user, so everything must be world-readable.
chmod -R u=rwX,go=rX "$out"
codesign --force --sign "${THEA_SIGN_ID:--}" "$out"
clang $flags test.c -o ../build/driver-test
../build/driver-test "$PWD/$out"
[ -z "$(find "$out" ! -perm -004)" ] || { echo "error: driver files are not world-readable"; exit 1; }
