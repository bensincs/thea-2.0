#!/bin/sh
# Installs Thea's server on Linux, for the person who runs this. It never uses root itself.
#   THEA_VERSION=1.2.3   a particular version      THEA_DIR=/path   somewhere other than ~/.local/share/thea
set -eu
releases=${THEA_RELEASES:-@RELEASES@}
releases=${releases%/}
dir=${THEA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/thea}

# Everything is checked before anything changes, and all problems are shown together.
problems=''
need() { problems="$problems
  - $1"; }
[ "$(uname -s)" = Linux ] || need 'Thea'\''s server runs on Linux. On a Mac or iPhone, install the Thea app instead.'
[ "$(id -u)" != 0 ] || need 'Run this as yourself, not as root or with sudo. She works with your account'\''s files and logins.'
case $(uname -m) in
  x86_64 | amd64) arch=x64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) arch=''; need "This kind of processor is not supported: $(uname -m)." ;;
esac
if ls /lib/ld-musl-* >/dev/null 2>&1; then need 'This Linux uses musl (such as Alpine). Use one with glibc, such as Ubuntu or Debian.'; fi
for tool in curl tar gzip sha256sum; do command -v "$tool" >/dev/null 2>&1 || need "$tool is missing. Install it with your package manager."; done
if [ -n "$arch" ] && ! ls /lib/*/libatomic.so.1 /lib64/libatomic.so.1 /usr/lib/libatomic.so.1 2>/dev/null | grep -q .; then
  need 'A small system library, libatomic, is missing. Ubuntu or Debian: sudo apt install libatomic1   Fedora: sudo dnf install libatomic'
fi
if ! command -v systemctl >/dev/null 2>&1; then need 'systemd is missing. It keeps Thea running.'
elif ! systemctl --user show-environment >/dev/null 2>&1; then need 'systemd is not running for your account. Log in directly (by SSH or on the screen), not through su or sudo.'; fi
if ! command -v az >/dev/null 2>&1; then need 'The Azure CLI is missing: https://aka.ms/install-azure-cli   Then run: az login'
elif ! az account get-access-token --output none >/dev/null 2>&1; then need 'The Azure CLI is not signed in. Run: az login'; fi
where=$dir; while [ ! -d "$where" ]; do where=$(dirname "$where"); done
[ -w "$where" ] || need "You cannot write to $where."
space=$(df -Pk "$where" | awk 'NR == 2 { print $4 }')
[ "$space" -ge 2000000 ] || need "Thea needs 2 GB of free space in $where."
if [ -n "$problems" ]; then
  printf 'Thea cannot be installed yet. Nothing has changed.\n%s\n\nFix these, then run this again.\n' "$problems" >&2
  exit 1
fi

if [ -x "$dir/current/bin/thea" ]; then
  echo "Thea is already in $dir, so this will update her."
  exec "$dir/current/bin/thea" update ${THEA_VERSION:+"$THEA_VERSION"}
fi

from=$releases/latest/download
[ -z "${THEA_VERSION:-}" ] || from=$releases/download/v$THEA_VERSION
mkdir -p "$dir/versions"
chmod 700 "$dir"
work=$(mktemp -d "$dir/versions/.new.XXXXXX")
trap 'rm -rf "$work"; rmdir "$dir/versions" "$dir" 2>/dev/null || true' EXIT INT TERM
curl -fsSL --retry 3 "$from/SHA256SUMS" -o "$work/SHA256SUMS" || { echo "No release was found at $from" >&2; exit 1; }
line=$(grep -E "^[a-f0-9]{64}  thea-server-[0-9]+\.[0-9]+\.[0-9]+-linux-$arch\.tar\.gz\$" "$work/SHA256SUMS" | head -n 1) || true
[ -n "$line" ] || { echo "That release has no download for linux $arch." >&2; exit 1; }
file=${line#*  }
version=${file#thea-server-}
version=${version%-linux-*}
echo "Downloading Thea $version..."
curl -fL --retry 3 --progress-bar "$from/$file" -o "$work/$file"
(cd "$work" && printf '%s\n' "$line" | sha256sum -c - >/dev/null) || { echo 'The download is damaged, so it was not installed.' >&2; exit 1; }
mkdir "$work/app"
tar -xzf "$work/$file" -C "$work/app" --strip-components=1
rm -rf "$dir/versions/$version"
mv "$work/app" "$dir/versions/$version"
rm -rf "$work"
trap - EXIT INT TERM
"$dir/versions/$version/bin/thea" setup || { echo "Setup did not finish. To try again: $dir/versions/$version/bin/thea setup" >&2; exit 1; }
