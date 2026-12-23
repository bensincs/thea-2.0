#!/bin/bash
# Builds the iPhone version of Thea. "simulator" needs no signing; "device" installs on a connected iPhone.
set -euo pipefail
cd "$(dirname "$0")"
./tailnet.sh
kind=${1:-simulator}; out="$PWD/build/phone"
mkdir -p "$out/Assets.xcassets/AppIcon.appiconset"
swift build --product TheaProbe > /dev/null
.build/debug/TheaProbe phone-icon "$out/Assets.xcassets/AppIcon.appiconset/icon.png"
echo '{"info":{"author":"xcode","version":1}}' > "$out/Assets.xcassets/Contents.json"
echo '{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > "$out/Assets.xcassets/AppIcon.appiconset/Contents.json"
python3 Signing/phone.py "${THEA_TEAM_ID:-}" "$out"
build() { xcodebuild -project "$out/Thea.xcodeproj" -scheme TheaPhone -configuration Release -derivedDataPath "$out/derived" "$@" build > "$out/build.log" 2>&1 || { grep -E "error:" "$out/build.log" | sort -u; echo "Build failed. See $out/build.log"; exit 1; }; }
if [ "$kind" = simulator ]; then
  build -sdk iphonesimulator -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO ARCHS=arm64
  app="$out/derived/Build/Products/Release-iphonesimulator/Thea.app"; [ -d "$app" ] || { echo "Xcode produced no app."; exit 1; }; echo "Built $app"
else
  : "${THEA_TEAM_ID:?Set THEA_TEAM_ID to an Apple Developer team signed in to Xcode.}"
  # A connected iPhone is registered with the team the first time.
  phone=$(xcrun xctrace list devices 2>/dev/null | sed -n '/== Devices ==/,/^$/p' | sed -nE 's/^.*(iPhone|iPad).*\(([0-9A-F-]{20,})\)$/\2/p' | head -1)
  [ -n "$phone" ] || { echo "Connect an iPhone by cable, unlock it and tap Trust."; exit 1; }
  build -destination "id=$phone" -allowProvisioningUpdates -allowProvisioningDeviceRegistration
  xcrun devicectl device install app --device "$phone" "$out/derived/Build/Products/Release-iphoneos/Thea.app"
fi
