import assert from "node:assert/strict";
import { test } from "node:test";
import { Store } from "@thea/db";
import { foundryEndpoint, Settings, type Appliers, type Live } from "./settings.js";

const defaults: Live = { foundryEndpoint: "https://first.openai.azure.com", voiceModel: "live", azureSignIn: "azure-cli", voiceIdleMinutes: 2, brainModel: "one/small", brainThinking: "low", workersEnabled: true, workerModel: "two/big", workerThinking: "high", workerLimit: 2, autonomyEnabled: true, autonomyPerHour: 120 };
function fixture(appliers: Appliers = {}) {
  const store = new Store(":memory:"), log: string[] = [];
  const make = (start = defaults) => new Settings(store, start, { async accounts() { return [{ id: "one", name: "One", models: [{ id: "one/small", name: "Small" }] }, { id: "two", name: "Two", models: [{ id: "two/big", name: "Big" }] }]; }, full: model => ({ small: "one/small", big: "two/big" })[model] ?? model, async checkVoice(live) { log.push("voice " + live.foundryEndpoint + " " + live.voiceModel); }, async applyBrain(live) { log.push("brain " + live.brainModel + " " + live.brainThinking); }, apply() { log.push("apply"); }, ...appliers });
  return { store, log, make, settings: make() };
}
test("changes are checked, applied at once, kept over a restart, and can be put back", async () => {
  const f = fixture(); try {
    await f.settings.update({ foundryEndpoint: "second.openai.azure.com/openai/v1", workerLimit: 1 }); assert.deepEqual(f.log, ["voice https://second.openai.azure.com live", "apply"]);
    assert.equal(f.make({ ...defaults, voiceModel: "newer" }).values().foundryEndpoint, "https://second.openai.azure.com", "saved values win over the environment"); assert.equal(f.make({ ...defaults, voiceModel: "newer" }).values().voiceModel, "newer", "untouched ones still follow it");
    f.log.length = 0; await f.settings.update({ workerThinking: "low" }); assert.deepEqual(f.log, ["apply"], "voice and brain are left alone");
    await f.settings.update({ foundryEndpoint: null, workerLimit: null, workerThinking: null }); assert.deepEqual(f.settings.values(), defaults); assert.deepEqual((await f.settings.view()).changed, []);
  } finally { f.store.close(); }
});
test("nothing is saved unless all of it works", async () => {
  const f = fixture({ async checkVoice() { throw new Error("no deployment"); } }), brain = fixture({ async applyBrain() { throw new Error("cannot start"); } }); try {
    await assert.rejects(f.settings.update({ voiceModel: "typo", workerLimit: 1 }), /no deployment/); await assert.rejects(brain.settings.update({ brainModel: "big" }), /cannot start/);
    for (const each of [f, brain]) { assert.deepEqual(each.settings.values(), defaults); assert.deepEqual(each.make().values(), defaults); }
    for (const bad of [{ port: 1 }, { __proto__x: 1 }, { workerLimit: 9 }, { workerLimit: "2" }, { brainThinking: "loads" }, { brainModel: "unknown" }, { autonomyEnabled: "yes" }, { voiceModel: "" }, { voiceIdleMinutes: 0 }]) await assert.rejects(f.settings.update(bad), JSON.stringify(bad));
  } finally { f.store.close(); brain.store.close(); }
});
test("her Azure token can only ever be sent to Azure", () => {
  assert.equal(foundryEndpoint(" https://my-thea.openai.azure.com/ "), "https://my-thea.openai.azure.com"); assert.equal(foundryEndpoint("my-thea.services.ai.azure.com"), "https://my-thea.services.ai.azure.com");
  for (const bad of ["http://my.openai.azure.com", "https://evil.test", "https://my.openai.azure.com.evil.test", "https://user:x@my.openai.azure.com", "https://my.openai.azure.com:8443", "https://evil.test/.openai.azure.com", "", "https://a.b.openai.azure.com"]) assert.throws(() => foundryEndpoint(bad), bad);
});
test("a new server says what is missing", async () => {
  const f = fixture(); try {
    const fresh = f.make({ ...defaults, foundryEndpoint: "", voiceModel: "", brainModel: "", workerModel: "", workersEnabled: false });
    await assert.rejects(fresh.update({ foundryEndpoint: "https://my.openai.azure.com" }), /both/); await assert.rejects(fresh.update({ workersEnabled: true }), /model for workers/);
    await fresh.update({ foundryEndpoint: "https://my.openai.azure.com", voiceModel: "live", brainModel: "small", workersEnabled: true, workerModel: "big" }); assert.equal(fresh.values().workersEnabled, true);
  } finally { f.store.close(); }
});
test("her models can come from any account, and older bare names still work", async () => {
  const f = fixture(); try {
    const old = f.make({ ...defaults, brainModel: "small", workerModel: "big" }); assert.equal(old.values().brainModel, "one/small"); assert.equal(old.values().workerModel, "two/big");
    await f.settings.update({ brainModel: "two/big" }); assert.deepEqual(f.log, ["brain two/big low", "apply"]); await f.settings.update({ workerModel: "small" }); assert.equal(f.settings.values().workerModel, "one/small");
    const view = await f.settings.view(); assert.deepEqual(view.accounts.map(account => account.name), ["One", "Two"]); assert.deepEqual(view.models, ["one/small", "two/big"]);
    await assert.rejects(f.settings.update({ brainModel: "three/huge" }), /any account/);
  } finally { f.store.close(); }
});
test("signing in gives her a model when she has none, and never moves her off one that works", async () => {
  const f = fixture(); try {
    const fresh = f.make({ ...defaults, brainModel: "", workerModel: "", workersEnabled: false }); await fresh.accountsChanged("two/big", true); assert.equal(fresh.values().brainModel, "two/big"); assert.equal(fresh.values().workerModel, "two/big"); assert.equal(fresh.values().workersEnabled, true);
    f.log.length = 0; await fresh.accountsChanged("one/small", false); assert.equal(fresh.values().brainModel, "two/big"); assert.deepEqual(f.log, []); await fresh.accountsChanged("one/small", true); assert.deepEqual(f.log, ["brain two/big low"], "a stopped brain is started again on the same model");
  } finally { f.store.close(); }
});
