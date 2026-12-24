#!/bin/bash
# Builds Tailscale into one framework for the Mac, iPhone and simulator. Needs Go. Skipped when nothing changed.
set -euo pipefail
cd "$(dirname "$0")"
source=${THEA_TAILNET_SOURCE:-../../packages/tailnet}; out=Frameworks/TheaNet.xcframework; work=build/tailnet
[ -d "$source" ] || { echo "Missing $source"; exit 1; }
stamp=$(cd "$source" && cat go.mod go.sum node/*.go lib/*.go | shasum -a 256 | cut -d' ' -f1)-universal-$(go version | tr -d ' /')
[ "$(cat Frameworks/stamp 2>/dev/null)" != "$stamp" ] || exit 0
rm -rf "$work" "$out"; mkdir -p "$work" Frameworks
build() { # name, GOOS, GOARCH, sdk, clang target
  local sdk; sdk=$(xcrun --sdk "$4" --show-sdk-path); mkdir -p "$work/$1/include"
  (cd "$source" && CGO_ENABLED=1 GOOS=$2 GOARCH=$3 CC="$(xcrun --sdk "$4" --find clang)" CGO_CFLAGS="-isysroot $sdk -target $5" CGO_LDFLAGS="-isysroot $sdk -target $5" \
    go build -trimpath -ldflags="-s -w" -buildmode=c-archive -o "$OLDPWD/$work/$1/libTheaNet.a" ./lib)
  mv "$work/$1/libTheaNet.h" "$work/$1/include/TheaNet.h"
  echo 'module TheaNet { header "TheaNet.h" export * }' > "$work/$1/include/module.modulemap"
}
build mac darwin arm64 macosx arm64-apple-macos14.0
build intel darwin amd64 macosx x86_64-apple-macos14.0
lipo -create "$work/mac/libTheaNet.a" "$work/intel/libTheaNet.a" -output "$work/both.a"; mv "$work/both.a" "$work/mac/libTheaNet.a"
build phone ios arm64 iphoneos arm64-apple-ios17.0
build simulator ios arm64 iphonesimulator arm64-apple-ios17.0-simulator
xcodebuild -create-xcframework $(for kind in mac phone simulator; do echo "-library $work/$kind/libTheaNet.a -headers $work/$kind/include"; done) -output "$out" > /dev/null
echo "$stamp" > Frameworks/stamp
