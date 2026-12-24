import { test } from "node:test"; import assert from "node:assert/strict"; import { mkdtempSync, readFileSync, statSync, writeFileSync } from "node:fs"; import { tmpdir } from "node:os"; import { join } from "node:path";
import { azure, checks, live, voice, workers, type Run } from "./checks.js"; import { readEnv, writeEnv } from "./env.js"; import { units, usefulPath } from "./service.js"; import { newer, pick, release, VERSION } from "./version.js"; import { findVoice } from "./foundry.js";
const answers = (known: Record<string, string | false>): Run => async (command, ...args) => { const line = [command, ...args].join(" "), key = Object.keys(known).find(start => line.startsWith(start)); return key === undefined ? { ok: false, missing: true, out: "" } : { ok: known[key] !== false, missing: false, out: known[key] || "" }; };

test("Azure must be installed and its login must still work", async () => {
  assert.match((await azure(answers({}))).fix!, /install-azure-cli/);
  assert.equal((await azure(answers({ "az account show": false }))).fix, "Run: az login");
  // The account is remembered after its login has run out.
  assert.equal((await azure(answers({ "az account show": '{"name":"Shop"}', "az account get-access-token": false }))).fix, "Run: az login");
  assert.deepEqual(await azure(answers({ "az account show": '{"name":"Shop"}', "az account get-access-token": "" })), { id: "azure", name: "Azure sign-in", state: "ok", detail: "Signed in, using Shop" });
});
test("a missing part switches off only itself, and always says how to fix it", async () => {
  const found = await checks({ home: tmpdir(), voice: { endpoint: "", model: "", signIn: "azure-cli" }, run: answers({}), accounts: async () => [], health: { ok: true, version: "1.0.0", brain: { state: "setup" }, board: { configured: true }, tailscale: { state: "https" } } });
  assert.equal(found.some(check => check.state === "fail"), false); for (const check of found) if (check.state !== "ok") assert.ok(check.fix, check.id);
  assert.equal(found.some(check => check.id === "voice"), false, "voice is not blamed for a missing Azure sign-in");
  assert.equal((await voice({ endpoint: "https://a.openai.azure.com", model: "m", signIn: "azure-cli" }, async () => { throw new Error("Denied."); })).detail, "Denied.");
  assert.match((await workers(answers({ rex: false }))).detail, /not running/); assert.equal(live(undefined)[0]!.state, "fail");
});
test("versions compare as numbers and only a listed, exact download is accepted", () => {
  assert.match(release.version, VERSION); assert.ok(newer("0.10.0", "0.9.9")); assert.ok(!newer("1.0.0", "1.0.0")); assert.ok(!newer("0.9.9", "1.0.0"));
  const sum = "a".repeat(64), list = `${sum}  install.sh\n${sum}  thea-server-1.2.3-linux-arm64.tar.gz\n${sum}  thea-server-1.2.3-linux-x64.tar.gz\n`;
  assert.deepEqual(pick(list, "x64"), { version: "1.2.3", file: "thea-server-1.2.3-linux-x64.tar.gz", sha256: sum });
  assert.equal(pick(list, "ia32"), undefined); assert.equal(pick(`${sum}  thea-server-../../x-linux-x64.tar.gz`, "x64"), undefined);
});
test("settings are added without disturbing the owner's own lines", () => {
  const file = join(mkdtempSync(join(tmpdir(), "thea-env-")), ".env"); writeFileSync(file, "# mine\nTHEA_PORT=4310\nOTHER='kept here'\n");
  writeEnv(file, { THEA_PORT: "4400", THEA_BRAIN_CWD: "/home/a b", THEA_SKIPPED: undefined });
  assert.equal(readFileSync(file, "utf8"), "# mine\nTHEA_PORT=4400\nOTHER='kept here'\nTHEA_BRAIN_CWD=\"/home/a b\"\n"); assert.deepEqual(readEnv(file), { THEA_PORT: "4400", OTHER: "kept here", THEA_BRAIN_CWD: "/home/a b" });
  assert.equal(statSync(file).mode & 0o777, 0o600); assert.throws(() => writeEnv(file, { THEA_PORT: "1\nEVIL=1" }));
});
test("the service quotes awkward folders and leaves out ones that vanish", () => {
  const made = units('/home/a b/50%', "/usr/bin"), text = made["thea.service"]!;
  assert.match(text, /ExecStart="\/home\/a b\/50%%\/current\/node\/bin\/node"/); assert.match(text, /Restart=always/); assert.ok(made["thea-board.service"]);
  assert.equal(usefulPath("/usr/bin:/run/user/1/x:relative:/usr/bin:/no/such/dir"), "/usr/bin");
});
test("only live voice models are offered", async () => {
  const found = await findVoice(answers({ "az cognitiveservices account list": JSON.stringify([{ name: "a", resourceGroup: "g", kind: "AIServices", properties: { customSubDomainName: "shop" } }, { name: "b", resourceGroup: "g", kind: "SpeechServices", properties: {} }]), "az cognitiveservices account deployment list --name a": JSON.stringify([{ name: "talk", properties: { model: { name: "gpt-live-1.2" } } }, { name: "text", properties: { model: { name: "gpt-6" } } }]) }));
  assert.deepEqual(found, [{ account: "a", deployment: "talk", endpoint: "https://shop.openai.azure.com" }]);
});
