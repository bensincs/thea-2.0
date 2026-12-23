import assert from "node:assert/strict";
import { test } from "node:test";
import { DEFAULT_SOUL, describeIdentity } from "@thea/shared";
import { Identity, Store } from "./index.js";

test("a new Thea knows nobody, then keeps what she is told across a restart", () => {
  const store = new Store(":memory:"); try {
    const first = new Identity(store); assert.equal(first.view().name, undefined); assert.equal(first.view().soul, DEFAULT_SOUL);
    assert.match(describeIdentity(first.view(), 1000), /ask what they would like to be called/);
    first.setName("  Priya  "); const tea = first.remember("Drinks tea, never coffee", "preference"); first.remember("Sister is called Asha", "person");
    assert.equal(first.remember("drinks tea, never coffee").id, tea.id, "no duplicates");
    first.remember("Drinks coffee since moving to Lisbon", "preference", tea.id);
    const again = new Identity(store).view(); assert.equal(again.name, "Priya"); assert.deepEqual(again.memories.map(m => m.text), ["Sister is called Asha", "Drinks coffee since moving to Lisbon"]);
    assert.match(describeIdentity(again, 1000, true), /YOUR OWNER is Priya[\s\S]*\[1\] Drinks coffee/);
  } finally { store.close(); }
});
test("forgetting removes the text everywhere, and limits hold", () => {
  const store = new Store(":memory:"); try {
    const identity = new Identity(store), secret = identity.remember("Is planning a surprise party");
    identity.forget(secret.id); assert.throws(() => identity.forget(secret.id));
    for (const table of ["settings", "decisions"]) assert.equal(JSON.stringify(store.db.prepare("SELECT * FROM " + table).all()).includes("surprise"), false, table);
    assert.throws(() => identity.remember("")); assert.throws(() => identity.remember("x".repeat(501))); assert.throws(() => identity.remember("New", "other", 99)); assert.throws(() => identity.setName("")); assert.throws(() => identity.setSoul("x".repeat(4001)));
    identity.setSoul("Dry and brief."); assert.equal(identity.view().custom, true); identity.setSoul(""); assert.equal(identity.view().soul, DEFAULT_SOUL);
    for (let i = 0; i < 300; i++) identity.remember("Fact number " + i, i === 0 ? "owner" : "other"); assert.throws(() => identity.remember("One more"), /full/);
    const shown = describeIdentity(identity.view(), 400, true); assert.match(shown, /Fact number 0\n/, "facts about the owner come first"); assert.match(shown, /use recall/); assert.ok(shown.length < 2500);
    assert.ok(identity.recall("number 250").some(m => m.text === "Fact number 250"));
  } finally { store.close(); }
});
