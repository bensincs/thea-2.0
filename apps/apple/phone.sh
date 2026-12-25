#!/bin/bash
# Builds the iPhone version of Thea. "simulator" needs no signing; "device" installs on a connected iPhone.
# "store" makes the signed App Store build, and "upload" also sends it to TestFlight. Both need THEA_SIGNING, THEA_KEY_ID and THEA_KEY_ISSUER, as in release.sh.
set -euo pipefail
cd "$(dirname "$0")"
./tailnet.sh
kind=${1:-simulator}; out="$PWD/build/phone"
mkdir -p "$out"
swift build --disable-keychain --product TheaProbe > /dev/null
.build/debug/TheaProbe phone-icons "$out/Assets.xcassets"
store=; if [ "$kind" = store ] || [ "$kind" = upload ]; then
  # A certificate and profile from the signing folder, so the App Store Connect key needs no right to make them.
  store=store; . Signing/keychain.sh; open_keychain distribution.cer distribution.key; export THEA_TEAM_ID=$(identity "Apple Distribution" | sed 's/.*(\(.*\))$/\1/'); profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profiles"; cp "$THEA_SIGNING/TheaPhone.mobileprovision" "$profiles/$(security cms -D -i "$THEA_SIGNING/TheaPhone.mobileprovision" 2>/dev/null | plutil -extract UUID raw -).mobileprovision"
fi
python3 Signing/phone.py "${THEA_TEAM_ID:-}" "$out" $store
build() { xcodebuild -packageAuthorizationProvider netrc -project "$out/Thea.xcodeproj" -scheme TheaPhone -configuration Release -derivedDataPath "$out/derived" "$@" build > "$out/build.log" 2>&1 || { grep -E "error:" "$out/build.log" | sort -u; echo "Build failed. See $out/build.log"; exit 1; }; }
if [ "$kind" = simulator ]; then
  build -sdk iphonesimulator -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO ARCHS=arm64
  app="$out/derived/Build/Products/Release-iphonesimulator/Thea.app"; [ -d "$app" ] || { echo "Xcode produced no app."; exit 1; }; echo "Built $app"
elif [ "$kind" = store ] || [ "$kind" = upload ]; then
  : "${THEA_TEAM_ID:?}" "${THEA_SIGNING:?}" "${THEA_KEY_ID:?}" "${THEA_KEY_ISSUER:?}"
  key=(-authenticationKeyPath "$THEA_SIGNING/AuthKey_$THEA_KEY_ID.p8" -authenticationKeyID "$THEA_KEY_ID" -authenticationKeyIssuerID "$THEA_KEY_ISSUER")
  rm -rf "$out/Thea.xcarchive" "$out/store"; where=export; [ "$kind" = store ] || where=upload
  xcodebuild -packageAuthorizationProvider netrc -project "$out/Thea.xcodeproj" -scheme TheaPhone -configuration Release -derivedDataPath "$out/derived" -destination "generic/platform=iOS" -archivePath "$out/Thea.xcarchive" archive > "$out/build.log" 2>&1 || { grep -E "error:" "$out/build.log" | sort -u; echo "Build failed. See $out/build.log"; exit 1; }
  plutil -create xml1 "$out/export.plist"; for pair in method:app-store-connect destination:$where teamID:$THEA_TEAM_ID signingStyle:manual "signingCertificate:Apple Distribution"; do plutil -insert "${pair%%:*}" -string "${pair#*:}" "$out/export.plist"; done
  plutil -insert provisioningProfiles -xml "<dict><key>app.theaagent</key><string>Thea App Store</string></dict>" "$out/export.plist"
  xcodebuild -exportArchive -archivePath "$out/Thea.xcarchive" -exportOptionsPlist "$out/export.plist" -exportPath "$out/store" "${key[@]}" > "$out/export.log" 2>&1 || { grep -iE "error" "$out/export.log" | sort -u; echo "Export failed. See $out/export.log"; exit 1; }
  [ "$kind" = upload ] && echo "Sent to TestFlight." || ls -lh "$out/store"
else
  : "${THEA_TEAM_ID:?Set THEA_TEAM_ID to an Apple Developer team signed in to Xcode.}"
  # A connected iPhone is registered with the team the first time.
  phone=$(xcrun xctrace list devices 2>/dev/null | sed -n '/== Devices ==/,/^$/p' | sed -nE 's/^.*(iPhone|iPad).*\(([0-9A-F-]{20,})\)$/\2/p' | head -1)
  [ -n "$phone" ] || { echo "Connect an iPhone by cable, unlock it and tap Trust."; exit 1; }
  build -destination "id=$phone" -allowProvisioningUpdates -allowProvisioningDeviceRegistration
  xcrun devicectl device install app --device "$phone" "$out/derived/Build/Products/Release-iphoneos/Thea.app"
fi
