#!/bin/bash
# Makes build/Thea.dmg, the download for other people: signed with a Developer ID and checked by Apple. build/appcast.xml tells
# apps that are already installed about it. Installs and publishes nothing. GitHub runs this for every release.
# THEA_SIGNING is a private folder with: developerID_application.cer, developer-id.key, Thea.provisionprofile, AuthKey_KEYID.p8 and update.key.
#   THEA_SIGNING=~/.config/thea-signing THEA_KEY_ID=... THEA_KEY_ISSUER=... ./release.sh
set -euo pipefail
cd "$(dirname "$0")"
: "${THEA_SIGNING:?}" "${THEA_KEY_ID:?}" "${THEA_KEY_ISSUER:?}"; umask 022
export THEA_DOWNLOADS=${THEA_DOWNLOADS:-https://github.com/bensincs/thea-2.0/releases}
. Signing/keychain.sh; open_keychain developerID_application.cer developer-id.key
export THEA_RELEASE_SIGN=$(identity "Developer ID Application") THEA_PROFILE=$THEA_SIGNING/Thea.provisionprofile
[ -n "$THEA_RELEASE_SIGN" ] || { echo 'The certificate and key do not go together.'; exit 1; }
export THEA_TEAM_ID=$(echo "$THEA_RELEASE_SIGN" | sed 's/.*(\(.*\))$/\1/')
./build.sh
app=build/Thea.app; disk=build/Thea.dmg
! grep -rl "$(cd ../.. && pwd)" "$app" || { echo 'The app has paths from this Mac in it.'; exit 1; }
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

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"); signer=.build/artifacts/sparkle/Sparkle/bin/sign_update
cat > build/appcast.xml <<X
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Thea</title><item>
<title>$version</title><pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
<sparkle:version>$version</sparkle:version><sparkle:shortVersionString>$version</sparkle:shortVersionString><sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
<sparkle:fullReleaseNotesLink>$THEA_DOWNLOADS/tag/v$version</sparkle:fullReleaseNotesLink>
<enclosure url="$THEA_DOWNLOADS/download/v$version/Thea.dmg" type="application/octet-stream" $("$signer" --ed-key-file "$THEA_SIGNING/update.key" "$disk") />
</item></channel></rss>
X
"$signer" --ed-key-file "$THEA_SIGNING/update.key" build/appcast.xml; "$signer" --verify --ed-key-file "$THEA_SIGNING/update.key" build/appcast.xml && echo "Signed the update feed for $version."
