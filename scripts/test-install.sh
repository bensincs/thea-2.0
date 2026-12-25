#!/usr/bin/env bash
# Installs, updates, breaks and removes a built server on a throwaway Linux machine, as a new owner would.
# It uses the real installer and downloads, but no real accounts. Do NOT run it where Thea is in use.
#   node scripts/release.mjs --arch x64 && bash scripts/test-install.sh --throwaway
set -euo pipefail
[ "${1:-}" = --throwaway ] || { echo 'Only for a throwaway machine: pass --throwaway'; exit 2; }
cd "$(dirname "${BASH_SOURCE[0]}")/.."
unset THEA_SERVICE THEA_DIR THEA_VERSION; export THEA_YES=1 THEA_TAILSCALE=false THEA_RELEASES=http://127.0.0.1:8099
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
site=$(mktemp -d); tools=$(mktemp -d); home=$HOME/.local/share/thea; arch=$(node -p process.arch); version=$(node -p 'require("./package.json").version')
[ ! -e "$home" ] || { echo "$home already exists."; exit 1; }
trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$site" "$tools"' EXIT
# A signing key of its own, as the real one is not here.
export THEA_UPDATE_KEY; THEA_UPDATE_KEY=$(node -e 'const k=require("crypto").generateKeyPairSync("ed25519").privateKey.export({format:"jwk"}),b=v=>Buffer.from(v,"base64url").toString("base64");require("fs").writeFileSync(process.argv[1],b(k.d));console.log(b(k.x))' "$tools/update.key")
step() { printf '\n== %s\n' "$*"; }
fails() { if "$@" >"$tools/out" 2>&1; then cat "$tools/out"; echo "That should have failed: $*"; exit 1; fi; cat "$tools/out"; }

# Later "releases" are made from the first: one good, one that spoils her data and then cannot start.
publish() { # version, break?
  local name=thea-server-$1-linux-$arch; mkdir -p "$site/download/v$1" "$tools/build"
  tar -xzf ".local/release/thea-server-$version-linux-$arch.tar.gz" -C "$tools/build"; [ "$1" = "$version" ] || mv "$tools/build/thea-server-$version-linux-$arch" "$tools/build/$name"
  sed -i "s/\"version\": \"$version\"/\"version\": \"$1\"/" "$tools/build/$name/package.json" "$tools/build/$name/release.json"
  [ -z "${2:-}" ] || cat > "$tools/build/$name/apps/server/dist/index.js" <<'J'
import { DatabaseSync } from "node:sqlite";
new DatabaseSync(process.env.THEA_HOME + "/.local/thea.db").exec("UPDATE settings SET value='spoiled' WHERE key='test'"); process.exit(1);
J
  tar -czf "$site/download/v$1/$name.tar.gz" -C "$tools/build" "$name"; rm -rf "$tools/build"
  sed 's#@RELEASES@#http://127.0.0.1:8099#' deploy/install.sh > "$site/download/v$1/install.sh"
  THEA_VERSION=$1 node scripts/sign.mjs "$site/download/v$1" "$tools/update.key" >/dev/null
}
latest() { mkdir -p "$site/latest"; ln -sfn "$site/download/v$1" "$site/latest/download"; }
cat > "$tools/note.cjs" <<'J'
const { DatabaseSync } = require("node:sqlite"), db = new DatabaseSync(process.argv[2]);
if (process.argv[3]) db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('test',?)").run(process.argv[3]);
console.log(db.prepare("SELECT value FROM settings WHERE key='test'").get()?.value);
J
note() { "$home/current/node/bin/node" "$tools/note.cjs" "$home/.local/thea.db" "$@"; }
first() { "$thea" status | head -n 1; }
publish "$version"; publish 99.0.1; publish 99.0.2 broken; publish 99.0.3; latest "$version"
python3 -m http.server 8099 --bind 127.0.0.1 --directory "$site" >/dev/null 2>&1 & server=$!; sleep 1
install() { curl -fsSL "$THEA_RELEASES/latest/download/install.sh" | sh; }

step 'Downloads, and starts nothing'
install; thea=$HOME/.local/bin/thea; "$thea" version; [ ! -e "$home/.env" ]; ! systemctl --user cat thea.service >/dev/null 2>&1
step 'Will not set up while the Azure CLI is signed out'
printf '#!/bin/sh\nexit 1\n' > "$tools/az"; chmod 755 "$tools/az"; export PATH=$tools:$PATH; fails "$thea" start; grep -q 'az login' "$tools/out"; [ ! -e "$home/.env" ]
step 'Sets up and starts'
cat > "$tools/az" <<'A'
#!/bin/sh
case "$*" in "account show"*) echo '{"name":"Test"}';; "account get-access-token"*) ;; *list*) echo '[]';; *) exit 1;; esac
A
"$thea" start; "$thea" doctor; [ "$(first)" = "Thea $version: running" ]; "$thea" start | grep -q 'is running'
step 'Changes settings'
mkdir -p "$HOME/work"; "$thea" configure; "$thea" configure folder "$HOME/work"; "$thea" configure port 4399; [ "$("$thea" configure port | head -n 1)" = 4399 ]; grep -q "THEA_BRAIN_CWD=$HOME/work" "$home/.env"
[ "$(first)" = "Thea $version: running" ]; fails "$thea" configure folder /no/such/place; fails "$thea" configure nonsense
step 'Puts a backup back'
note before; "$home/current/node/bin/node" --input-type=module - "$home" "$tools" <<'J'
import { createRequire } from "node:module"; import { writeFileSync } from "node:fs"; import { pathToFileURL } from "node:url";
const [home, out] = process.argv.slice(2), load = createRequire(home + "/current/apps/server/package.json"), { pack, encrypt } = await import(pathToFileURL(load.resolve("@thea/backup"))), age = await import(pathToFileURL(createRequire(home + "/current/packages/backup/package.json").resolve("age-encryption")));
const key = await age.generateX25519Identity(); writeFileSync(out + "/key.txt", key); writeFileSync(out + "/copy.age", await encrypt(await pack({ home, dbPath: home + "/.local/thea.db" }), await age.identityToRecipient(key)));
J
note after; fails "$thea" backup restore "$tools/key.txt" "$tools/copy.age"; [ "$(note)" = after ]
"$thea" backup restore "$tools/key.txt" "$tools/copy.age" --yes; [ "$(note)" = before ]; [ "$(first)" = "Thea $version: running" ]; ls -d "$home"/before-restore-*
step 'Comes back after a crash'
kill -9 "$(systemctl --user show thea.service -p MainPID --value)"; for _ in $(seq 30); do sleep 1; if [ "$(first)" = "Thea $version: running" ]; then break; fi; done; first; [ "$(first)" = "Thea $version: running" ]
step 'Updates and keeps her data'
note kept; latest 99.0.1; "$thea" update; [ "$(note)" = kept ]; [ "$(first)" = 'Thea 99.0.1: running' ]; fails "$thea" update "$version"
step 'Puts the old version and her data back when an update is broken'
latest 99.0.2; fails "$thea" update; [ "$(note)" = kept ]; [ "$(first)" = 'Thea 99.0.1: running' ]
step 'Updates from the app, and says how it went'
printf 'THEA_RELEASES=%s\nTHEA_UPDATE_KEY=%s\n' "$THEA_RELEASES" "$THEA_UPDATE_KEY" >> "$home/.env"; "$thea" restart
cat > "$tools/app.mjs" <<'J'
const at = "http://127.0.0.1:4399", wait = ms => new Promise(done => setTimeout(done, ms)), [wanted, version] = process.argv.slice(2);
const call = async (path, data) => { const hello = await fetch(at + "/api/bootstrap"), { csrf } = await hello.json(); return (await fetch(at + path, { method: data ? "POST" : "GET", headers: { "Content-Type": "application/json", "X-Thea-Csrf": csrf, Cookie: hello.headers.get("set-cookie").split(";")[0] }, ...(data ? { body: JSON.stringify(data) } : {}) })).json(); };
console.log(await call("/api/updates/start", {})); let now;
for (let i = 0; i < 150; i++) { await wait(1000); now = await call("/api/updates").catch(() => undefined); if (now?.step?.version === version && ["done", "failed"].includes(now.step.state)) break; }
console.log(now); process.exit(now?.step?.version === version && now.step.state === wanted ? 0 : 1);
J
node "$tools/app.mjs" failed 99.0.2; [ "$(note)" = kept ]; [ "$(first)" = 'Thea 99.0.1: running' ]; latest 99.0.3; node "$tools/app.mjs" done 99.0.3; [ "$(note)" = kept ]; [ "$(first)" = 'Thea 99.0.3: running' ]
step 'Refuses a release someone else signed'
publish 99.0.4; echo AAAA > "$site/download/v99.0.4/SHA256SUMS.sig"; latest 99.0.4; fails "$thea" update; grep -q 'not signed' "$tools/out"; [ "$(first)" = 'Thea 99.0.3: running' ]
step 'Refuses a damaged download'
publish 99.0.5; latest 99.0.5; echo x >> "$site/download/v99.0.5/thea-server-99.0.5-linux-$arch.tar.gz"; fails "$thea" update; grep -q damaged "$tools/out"
step 'Uninstalls'
"$thea" uninstall; [ -e "$home/.env" ]; [ ! -e "$home/versions" ]; latest "$version"; install >/dev/null; "$thea" start >/dev/null; [ "$(note)" = kept ]; "$thea" uninstall --purge --yes; [ ! -e "$home" ]
printf '\nAll passed.\n'
