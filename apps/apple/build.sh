#!/bin/bash
# Builds, tests and signs Thea.app locally. Run on a Mac with Xcode. release.sh uses it to make the download.
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -n 's/.*"version": "\(.*\)".*/\1/p' ../../package.json | head -1)
# The download works on every Mac. Local builds are for this one, which is quicker.
kinds=("$(uname -m)"); [ -z "${THEA_RELEASE_SIGN:-}${THEA_UNIVERSAL:-}" ] || kinds=(arm64 x86_64)
# One processor at a time, joined below: building both at once loses the Tailscale library in some versions of Xcode.
build() { swift build --disable-keychain -c release --arch "$kind" -Xswiftc -file-prefix-map -Xswiftc "$PWD=." "$@"; }
./tailnet.sh
mkdir -p build
Driver/build.sh
swift test --disable-keychain 2>&1 | grep -vE "passed|started" | tail -n 40
rm -rf build/parts; mkdir -p build/parts
for kind in "${kinds[@]}"; do
  build --product Thea; build --product TheaCamera; bin=$(build --show-bin-path)
  for name in Thea TheaCamera; do cp "$bin/$name" "build/parts/$name-$kind"; done
done
for name in Thea TheaCamera; do lipo -create build/parts/$name-* -output build/parts/$name; done
# Debugging details name folders on this Mac, which nobody else needs.
[ "${#kinds[@]}" = 1 ] || strip -S -x build/parts/Thea build/parts/TheaCamera
app=build/Thea.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"; plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
# Without this, the app never looks for updates.
[ -z "${THEA_DOWNLOADS:-}" ] || plutil -replace SUFeedURL -string "$THEA_DOWNLOADS/latest/download/appcast.xml" "$app/Contents/Info.plist"
rm -rf build/Thea.iconset; mkdir -p build/Thea.iconset
.build/debug/TheaProbe icon build/Thea.iconset build/standby.png
iconutil -c icns build/Thea.iconset -o "$app/Contents/Resources/Thea.icns"
cp -R build/TheaAudio.driver "$app/Contents/Resources/"
cp build/parts/Thea "$app/Contents/MacOS/"
cp -R "$bin/WebRTC.framework" "$bin/Sparkle.framework" "$app/Contents/Frameworks/"
# Only needed by sandboxed apps.
rm -rf "$app/Contents/Frameworks/Sparkle.framework/"{XPCServices,Versions/B/XPCServices}
camera="$app/Contents/Library/SystemExtensions/app.theaagent.camera.systemextension"
mkdir -p "$camera/Contents/MacOS"
cp build/parts/TheaCamera "$camera/Contents/MacOS/"
mkdir -p "$camera/Contents/Resources"; cp build/standby.png "$camera/Contents/Resources/"
sed "s/TEAM_ID/${THEA_TEAM_ID:-UNSIGNED}/" Camera/Info.plist > "$camera/Contents/Info.plist"

# With THEA_TEAM_ID set to a paid Apple Developer team that is signed in to Xcode, Xcode creates
# the certificate and profiles. Without it the app is signed locally and macOS refuses the camera.
sign=-
if [ -n "${THEA_RELEASE_SIGN:-}" ]; then
  # Ready for other people's Macs: a Developer ID, Apple's hardened runtime, and the profile that allows the camera.
  work="$PWD/build/signing"; rm -rf "$work"; mkdir -p "$work"; sign=$THEA_RELEASE_SIGN; : "${THEA_TEAM_ID:?}" "${THEA_PROFILE:?}"
  for kind in app extension; do sed "s/TEAM_ID/$THEA_TEAM_ID/" "Camera/$kind.entitlements" > "$work/$kind.entitlements"; done
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $THEA_TEAM_ID.app.theaagent" -c "Add :com.apple.developer.team-identifier string $THEA_TEAM_ID" "$work/app.entitlements"
  cp "$THEA_PROFILE" "$app/Contents/embedded.provisionprofile"
  cameraRights=(--entitlements "$work/extension.entitlements"); appRights=(--entitlements "$work/app.entitlements"); hard=(--options runtime --timestamp)
elif [ -n "${THEA_TEAM_ID:-}" ]; then
  work="$PWD/build/signing"; rm -rf "$work"; mkdir -p "$work"
  for kind in app extension; do sed "s/TEAM_ID/$THEA_TEAM_ID/" "Camera/$kind.entitlements" > "$work/$kind.entitlements"; done
  cp "$app/Contents/Info.plist" "$work/app.plist"; cp "$camera/Contents/Info.plist" "$work/extension.plist"
  python3 Signing/project.py "$THEA_TEAM_ID" "$work"
  for target in TheaCameraSigning TheaSigning; do
    # Naming this Mac as the destination lets Xcode register it with the team.
    xcodebuild -project "$work/Signing.xcodeproj" -scheme "$target" -destination "platform=macOS,arch=$(uname -m)" -configuration Debug -derivedDataPath "$work/derived" -allowProvisioningUpdates -allowProvisioningDeviceRegistration SYMROOT="$work/products" OBJROOT="$work/objects" build > "$work/$target.log" 2>&1 || { grep -E "error:" "$work/$target.log" | sort -u; echo "Signing setup failed. See $work/$target.log"; exit 1; }
  done
  adopt() { # stub product, real bundle: reuse the profile and entitlements Xcode approved
    # Only the app needs a profile; the camera's permissions are not restricted ones.
    [ ! -f "$1/Contents/embedded.provisionprofile" ] || cp "$1/Contents/embedded.provisionprofile" "$2/Contents/"
    codesign -d --entitlements - --xml "$1" 2>/dev/null > "$2.entitlements"
    mv "$2.entitlements" "$work/$(basename "$2").entitlements"
  }
  adopt "$work/products/Debug/TheaCameraSigning.systemextension" "$camera"
  adopt "$work/products/Debug/TheaSigning.app" "$app"
  sign=$(codesign -dvv "$work/products/Debug/TheaSigning.app" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p' | head -1)
  cameraRights=(--entitlements "$work/$(basename "$camera").entitlements"); appRights=(--entitlements "$work/Thea.app.entitlements")
fi
codesign --force ${hard[@]+"${hard[@]}"} --sign "$sign" "$app/Contents/Resources/TheaAudio.driver"
codesign --force ${hard[@]+"${hard[@]}"} --sign "$sign" "$app/Contents/Frameworks/WebRTC.framework"
for part in Versions/B/Autoupdate Versions/B/Updater.app ""; do codesign --force ${hard[@]+"${hard[@]}"} --sign "$sign" "$app/Contents/Frameworks/Sparkle.framework/$part"; done
codesign --force ${hard[@]+"${hard[@]}"} --sign "$sign" ${cameraRights[@]+"${cameraRights[@]}"} "$camera"
codesign --force ${hard[@]+"${hard[@]}"} --sign "$sign" ${appRights[@]+"${appRights[@]}"} "$app"
codesign --verify --deep --strict "$app"
! grep -rl "$(cd ../.. && pwd)" "$app" || { echo "The app has paths from this Mac in it."; [ -z "${THEA_RELEASE_SIGN:-}${THEA_UNIVERSAL:-}" ] || exit 1; }
echo "Built $PWD/$app"
