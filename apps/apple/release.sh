#!/bin/bash
# Makes build/Thea.dmg, the download for other people: signed with a Developer ID and checked by Apple. Installs and publishes nothing.
# THEA_SIGNING is a private folder with: developerID_application.cer, developer-id.key, Thea.provisionprofile and AuthKey_KEYID.p8.
#   THEA_SIGNING=~/.config/thea-signing THEA_KEY_ID=... THEA_KEY_ISSUER=... ./release.sh
set -euo pipefail
cd "$(dirname "$0")"
: "${THEA_SIGNING:?}" "${THEA_KEY_ID:?}" "${THEA_KEY_ISSUER:?}"; umask 022
export THEA_DOWNLOADS=${THEA_DOWNLOADS:-https://github.com/bensincs/thea-2.0/releases}
# A keychain of its own, gone again afterwards, so nothing is added to yours and nothing asks for a password.
chain=$(mktemp -d)/thea.keychain-db; secret=$(openssl rand -hex 24); before=$(security list-keychains -d user | tr -d '"')
clean() { security list-keychains -d user -s $before; security delete-keychain "$chain" 2>/dev/null || true; rm -rf "$(dirname "$chain")"; }; trap clean EXIT
security create-keychain -p "$secret" "$chain"; security set-keychain-settings -lut 7200 "$chain"; security unlock-keychain -p "$secret" "$chain"
curl -fsS https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer -o "$(dirname "$chain")/apple.cer"
for file in "$(dirname "$chain")/apple.cer" "$THEA_SIGNING/developerID_application.cer"; do security import "$file" -k "$chain" -T /usr/bin/codesign > /dev/null; done
security import "$THEA_SIGNING/developer-id.key" -k "$chain" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$chain" > /dev/null; security list-keychains -d user -s "$chain" $before
export THEA_RELEASE_SIGN=$(security find-identity -v -p codesigning "$chain" | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1) THEA_PROFILE=$THEA_SIGNING/Thea.provisionprofile
[ -n "$THEA_RELEASE_SIGN" ] || { echo 'The certificate and key do not go together.'; exit 1; }
export THEA_TEAM_ID=$(echo "$THEA_RELEASE_SIGN" | sed 's/.*(\(.*\))$/\1/')
./build.sh
app=build/Thea.app; disk=build/Thea.dmg
! grep -rl "$HOME" "$app" || { echo 'The app has paths from this Mac in it.'; exit 1; }
approve() { # Apple looks for malware and signing mistakes, usually within minutes
  local answer; answer=$(xcrun notarytool submit "$1" --key "$THEA_SIGNING/AuthKey_$THEA_KEY_ID.p8" --key-id "$THEA_KEY_ID" --issuer "$THEA_KEY_ISSUER" --wait --timeout 30m --output-format json); echo "$answer"
  [ "$(echo "$answer" | plutil -extract status raw -)" = Accepted ] || { xcrun notarytool log "$(echo "$answer" | plutil -extract id raw -)" --key "$THEA_SIGNING/AuthKey_$THEA_KEY_ID.p8" --key-id "$THEA_KEY_ID" --issuer "$THEA_KEY_ISSUER"; exit 1; }
}
ditto -c -k --keepParent "$app" build/Thea.zip; approve build/Thea.zip; xcrun stapler staple "$app"; rm build/Thea.zip
stage=$(mktemp -d); ditto "$app" "$stage/Thea.app"; ln -s /Applications "$stage/Applications"; rm -f "$disk"
hdiutil create -volname Thea -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$disk" > /dev/null; rm -rf "$stage"
codesign --sign "$THEA_RELEASE_SIGN" --timestamp "$disk"; approve "$disk"; xcrun stapler staple "$disk"
spctl --assess --type open --context context:primary-signature --verbose=2 "$disk"; spctl --assess --type execute --verbose=2 "$app"
lipo -archs "$app/Contents/MacOS/Thea"; ls -lh "$disk"
