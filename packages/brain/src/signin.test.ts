import { test } from "node:test"; import assert from "node:assert/strict"; import { setTimeout as sleep } from "node:timers/promises"; import { SignIns } from "./signin.js";
type Login = (type: string, on: { signal: AbortSignal; prompt(p: object): Promise<string>; notify(e: object): void }) => Promise<unknown>;
function fixture(login: Login) {
  const stored = new Set<string>(["old"]), log: string[] = [], providers = [{ id: "acme", name: "Acme", auth: { oauth: {}, apiKey: { login() {} } } }, { id: "keys", name: "Keys", auth: { apiKey: { login() {} } } }, { id: "ambient", name: "Ambient", auth: { apiKey: {} } }];
  const runtime = { getProviders: () => providers, getProvider: (id: string) => providers.find(item => item.id === id), async getAvailable() { return [{ provider: "ambient", id: "a" }, ...[...stored].filter(id => id !== "old").map(id => ({ provider: id, id: "m" }))]; }, async listCredentials() { return [...stored].map(providerId => ({ providerId })); }, async logout(id: string) { stored.delete(id); }, async login(id: string, type: string, on: never) { await login(type, on); stored.add(id); } };
  const signIns = new SignIns(async () => runtime as never, async () => rejects); let rejects = false; signIns.changed = async (kind, id) => { log.push(kind + " " + id); }; const until = async (state: string) => { for (let i = 0; i < 100 && signIns.view()?.state !== state; i++) await sleep(5); assert.equal(signIns.view()?.state, state); return signIns.view()!; };
  return { signIns, log, until, reject() { rejects = true; } };
}
test("a sign-in is walked through one step at a time, choosing a code over a page on the server", async () => {
  let chosen = ""; const f = fixture(async (_type, on) => { chosen = await on.prompt({ type: "select", message: "How:", options: [{ id: "browser", label: "Browser" }, { id: "device", label: "Device code" }] }); on.notify({ type: "device_code", userCode: "AB-12", verificationUri: "https://acme.test/device" }); await sleep(200); });
  const first = await f.signIns.start("acme", "account"); assert.equal(chosen, "device"); assert.deepEqual(first.link, { url: "https://acme.test/device", code: "AB-12" }); assert.equal(first.state, "waiting");
  const done = await f.until("done"); assert.equal(done.link, undefined); assert.deepEqual(f.log, ["added acme"]); assert.deepEqual((await f.signIns.list()).accounts.map(item => [item.id, item.models, item.removable]), [["acme", 1, true], ["ambient", 1, false], ["old", 0, true]]);
});
test("a key is asked for, checked, passed on and never shown again", async () => {
  let got = ""; const f = fixture(async (type, on) => { assert.equal(type, "api_key"); got = await on.prompt({ type: "secret", message: "Enter Keys API key" }); });
  const view = await f.signIns.start("keys", "key"); assert.equal(view.ask!.kind, "secret"); assert.throws(() => f.signIns.answer(view.ask!.id, " "), /Enter the key/); assert.throws(() => f.signIns.answer("wrong", "x"), /no longer open/);
  f.signIns.answer(view.ask!.id, " sk-very-secret "); assert.equal(JSON.stringify(await f.until("done")).includes("very-secret"), false); assert.equal(got, "sk-very-secret");
});
test("a key the provider refuses is not kept", async () => {
  const f = fixture(async (_type, on) => { await on.prompt({ type: "secret", message: "Key" }); }); f.reject(); const view = await f.signIns.start("keys", "key"); f.signIns.answer(view.ask!.id, "wrong");
  assert.equal((await f.until("failed")).message, "Keys did not accept that key."); assert.equal((await f.signIns.list()).accounts.some(item => item.id === "keys"), false); assert.deepEqual(f.log, []);
});
test("failures are plain, cancelling stops it, and only real sign-ins can be removed", async () => {
  const bad = fixture(async () => { throw new Error('Token refused: {"secret":"abc"}\nstack'); }); await bad.signIns.start("acme", "account"); assert.equal((await bad.until("failed")).message, "Token refused:"); assert.deepEqual(bad.log, []);
  let stopped = false; const slow = fixture((_t, on) => new Promise((_yes, no) => { on.notify({ type: "auth_url", url: "javascript:alert(1)" }); on.signal.addEventListener("abort", () => { stopped = true; no(new Error("aborted")); }); }));
  const view = await slow.signIns.start("acme", "account"); assert.equal(view.link, undefined, "only web addresses are ever opened"); slow.signIns.cancel(); await sleep(5); assert.equal(stopped, true); assert.equal(slow.signIns.view(), undefined); assert.deepEqual(slow.log, []);
  await assert.rejects(slow.signIns.start("keys", "account"), /that way/); await assert.rejects(slow.signIns.start("nobody", "key"), /does not know/); await assert.rejects(slow.signIns.remove("ambient"), /environment/); await slow.signIns.remove("old"); assert.deepEqual(slow.log, ["removed old"]);
});
