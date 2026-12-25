import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, sign } from "node:crypto";
import { Store } from "@thea/db";
import { signed } from "./version.js";
import { Updates, type Step } from "./updates.js";

test("only the right key's signature is accepted", () => {
  const { privateKey } = generateKeyPairSync("ed25519"), key = Buffer.from(privateKey.export({ format: "jwk" }).x!, "base64url").toString("base64"), text = "abc  file\n", by = sign(null, Buffer.from(text), privateKey).toString("base64");
  assert.ok(signed(text, by, key)); assert.ok(!signed(text + "x", by, key)); assert.ok(!signed(text, by)); assert.ok(!signed(text, "", key));
});
test("automatic updates wait a day, happen at night, and never repeat a failure", async () => {
  const store = new Store(":memory:"), started: string[] = []; let step: Step | undefined, now = Date.parse("2027-01-10T12:00:00Z"), version = "1.1.0";
  const updates = new Updates(store, { version: "1.0.0", downloads: "x", timezone: () => "Europe/London", now: () => now, updater: { step: () => step, async start(found, by) { started.push(found.version + " " + by); } }, look: async () => ({ version, commit: "", date: "2027-01-10T01:00:00Z", api: 1, sums: "", from: "" }) });
  await updates.tick(); assert.equal(updates.view().latest, "1.1.0"); assert.deepEqual(started, []);
  now = Date.parse("2027-01-11T00:30:00Z"); await updates.tick(); now = Date.parse("2027-01-11T12:00:00Z"); await updates.tick(); assert.deepEqual(started, []);
  now = Date.parse("2027-01-12T03:00:00Z"); updates.automatic(false); await updates.tick(); assert.deepEqual(started, []);
  updates.automatic(true); await updates.tick(); assert.deepEqual(started, ["1.1.0 automatic"]);
  step = { version, state: "waiting", time: now }; await assert.rejects(updates.start(), /under way/);
  step = { version, state: "failed", time: now }; await updates.tick(); assert.equal(started.length, 1); await updates.start(); assert.equal(started[1], "1.1.0 owner");
  version = "0.9.0"; await updates.check(); assert.equal(updates.view().latest, null); await assert.rejects(updates.start(), /up to date/); store.close();
});
