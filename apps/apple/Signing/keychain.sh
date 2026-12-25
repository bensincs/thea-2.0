# For release.sh and phone.sh: a keychain of its own, gone again afterwards, so nothing is added to yours and nothing asks for a password.
#   open_keychain developerID_application.cer developer-id.key      names are files in THEA_SIGNING
open_keychain() {
  chain=$(mktemp -d)/thea.keychain-db; secret=$(openssl rand -hex 24); before=$(security list-keychains -d user | tr -d '"')
  trap close_keychain EXIT
  security create-keychain -p "$secret" "$chain"; security set-keychain-settings -lut 7200 "$chain"; security unlock-keychain -p "$secret" "$chain"
  for name in DeveloperIDG2CA AppleWWDRCAG3; do curl -fsS --retry 3 "https://www.apple.com/certificateauthority/$name.cer" -o "$(dirname "$chain")/$name.cer"; security import "$(dirname "$chain")/$name.cer" -k "$chain" > /dev/null; done
  for name in "$@"; do security import "$THEA_SIGNING/$name" -k "$chain" -T /usr/bin/codesign > /dev/null; done
  security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$chain" > /dev/null; security list-keychains -d user -s "$chain" $before
}
close_keychain() { security list-keychains -d user -s $before; security delete-keychain "$chain" 2>/dev/null || true; rm -rf "$(dirname "$chain")"; }
# The name of the certificate in it, such as "Developer ID Application".
identity() { security find-identity -v -p codesigning "$chain" | sed -n "s/.*\"\($1: .*\)\"/\1/p" | head -1; }
