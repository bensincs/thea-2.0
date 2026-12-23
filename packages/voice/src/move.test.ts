import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { Store } from "@thea/db";
import type { BrainPort, BrainResult, LiveEvent, VoiceStatus } from "@thea/shared";
import { VoiceService, type VoicePolicy } from "./index.js";

function fixture(policy: VoicePolicy = {}, confirmed: boolean | void = true) {
  const store = new Store(":memory:"), statuses: VoiceStatus[] = [], sent: { call: number; type: string; content: string }[] = [], log: string[] = [], cancelled: string[] = [], answers: ((r: BrainResult) => void)[] = [];
  let emit!: (event: LiveEvent) => void, calls = 0, seed = "";
  const brain: BrainPort = { ask: () => new Promise(yes => { answers.push(yes); }), async cancel(ids) { cancelled.push(...ids); for (const yes of answers.splice(0, ids.length)) yes({ status: "stopped" }); }, health: () => ({ state: "ready", model: "f", thinking: "low", login: "verified" }), async shutdown() {} };
  const voice = new VoiceService(store, { async open(_offer, event, _ended, context) { const call = ++calls; log.push("open" + call); emit = event; seed = context || ""; return { answer: "v=0", send(e) { sent.push({ call, ...e as { type: string; content: string } }); }, async close() { log.push("close" + call); return confirmed; } }; } },
    update => { if (update.type === "voice") statuses.push(update.data); }, 5000, brain, () => {}, { callGapMs: 0, pollMs: 5000, ...policy });
  return { store, voice, statuses, sent, log, cancelled, answers, seed: () => seed, emit: (event: LiveEvent) => emit(event), async done() { await voice.shutdown(); store.close(); } };
}
test("everyone sees which device has the call, and whether it is muted", async () => {
  const f = fixture(); try {
    await f.voice.open("m", "mac", "v=0", false, { device: "mac" }); assert.equal(f.voice.status.device, "mac"); assert.equal(f.voice.status.muted, undefined);
    const before = f.statuses.length; f.voice.heartbeat("m", "mac", { muted: true }); f.voice.heartbeat("m", "mac", { muted: true }); assert.equal(f.voice.status.muted, true); assert.equal(f.statuses.length, before + 1, "only changes are announced");
    await f.voice.close("m", "mac"); assert.deepEqual(f.voice.status, { state: "off", session: "m" });
  } finally { await f.done(); }
});
test("moving ends the old call first and finishes its request on the new device", async () => {
  const f = fixture(); try {
    await f.voice.open("m", "mac", "v=0", false, { device: "mac" });
    f.emit({ type: "session.input_transcript.delta", event_id: "t", delta: "How is the build?", item_id: "u" }); f.emit({ type: "session.delegation.created", event_id: "d", delegation: { id: "d" } }); await sleep(700); assert.equal(f.answers.length, 1);
    await assert.rejects(f.voice.open("x", "phone", "v=0", false, { device: "iphone" }), /Another voice session/, "an ordinary call never takes over");
    await f.voice.open("p", "phone", "v=0", false, { device: "iphone", move: true });
    assert.deepEqual(f.log, ["open1", "close1", "open2"], "never two at once"); assert.equal(f.voice.status.device, "iphone"); assert.match(f.seed(), /How is the build/);
    assert.ok(f.statuses.some(s => s.session === "m" && s.state === "off" && s.message === "Moved to your iPhone.")); assert.deepEqual(f.cancelled, []);
    assert.throws(() => f.voice.heartbeat("m", "mac")); await f.voice.close("m", "mac"); assert.equal(f.voice.status.session, "p", "the old device cannot end the new call");
    f.answers.shift()!({ status: "answered", answer: "It passed." }); await sleep(400);
    const given = f.sent.filter(e => /It passed/.test(e.content)); assert.equal(given.length, 1); assert.equal(given[0]!.call, 2); assert.equal(f.store.db.prepare("SELECT status FROM delegations").get()!.status, "sent");
  } finally { await f.done(); }
});
test("a move that cannot succeed leaves the working call alone", async () => {
  const soon = fixture({ callGapMs: 60_000 }); try {
    await soon.voice.open("m", "mac", "v=0", false, { device: "mac" });
    await assert.rejects(soon.voice.open("p", "phone", "v=0", false, { move: true }), (e: { status: number; retryAfter: number }) => e.status === 429 && e.retryAfter > 50 && e.retryAfter <= 60);
    assert.deepEqual(soon.log, ["open1"]); assert.equal(soon.voice.status.session, "m");
  } finally { await soon.done(); }
  const meeting = fixture(); try {
    await meeting.voice.open("m", "mac", "v=0", true, { device: "mac" }); await assert.rejects(meeting.voice.open("p", "phone", "v=0", false, { move: true }), /in a meeting on your Mac/); assert.deepEqual(meeting.log, ["open1"]);
  } finally { await meeting.done(); }
});
test("two devices grabbing at once, or an unconfirmed ending, never give two calls", async () => {
  const race = fixture(); try {
    await race.voice.open("m", "mac", "v=0"); const both = await Promise.allSettled([race.voice.open("a", "phone", "v=0", false, { move: true }), race.voice.open("b", "ipad", "v=0", false, { move: true })]);
    assert.equal(both.filter(r => r.status === "fulfilled").length, 1); assert.deepEqual(race.log, ["open1", "close1", "open2"]);
  } finally { await race.done(); }
  const unsure = fixture({}, false); try {
    await unsure.voice.open("m", "mac", "v=0"); await assert.rejects(unsure.voice.open("a", "phone", "v=0", false, { move: true }), /could not be confirmed/); assert.deepEqual(unsure.log, ["open1", "close1"]); assert.equal(unsure.voice.status.state, "off");
  } finally { await unsure.done(); }
});
