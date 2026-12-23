import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { Store } from "@thea/db";
import { Schedules, type Delivery } from "./index.js";

const START = Date.UTC(2026, 11, 23, 10, 0); // 14:00 in Dubai, a Wednesday
function fixture(store = new Store(":memory:")) {
  const state = { now: START, zone: "Asia/Dubai" as string | undefined, call: false, whatsapp: true }, said: string[] = [], sent: { text: string; to?: string }[] = [], shown: string[] = [], ran: string[] = [];
  let finish: ((text: string) => void) | undefined;
  const delivery: Delivery = { timezone: () => state.zone, owner: () => "1@s", async speak(text) { if (state.call) said.push(text); return state.call; }, message(_id, text, to) { if (state.whatsapp) sent.push({ text, ...(to ? { to } : {}) }); return state.whatsapp; }, show(_id, text) { shown.push(text); }, run(task) { ran.push(task); return new Promise(yes => { finish = yes; }); } };
  const make = () => new Schedules(store, delivery, () => state.now);
  return { store, state, said, sent, shown, ran, make, schedules: make(), finish: (text: string) => finish!(text), async at(time: number, schedules: Schedules) { state.now = time; schedules.tick(); await sleep(5); } };
}
const minute = 60_000, day = 86_400_000;
test("said in a call; otherwise WhatsApp and a notification; never both", async () => {
  const f = fixture(); try {
    const first = f.schedules.add({ text: "Call the dentist", at: "2026-12-23T17:00" }); assert.equal(first.next, START + 180 * minute); assert.match(first.when, /Wednesday.*17:00/);
    f.schedules.add({ text: "Stretch", inMinutes: 5 });
    f.state.call = true; await f.at(START + 5 * minute, f.schedules); assert.deepEqual(f.said, ["Reminder: Stretch"]); assert.deepEqual(f.sent, []); assert.deepEqual(f.shown, []);
    f.state.call = false; await f.at(START + 180 * minute, f.schedules); assert.deepEqual(f.sent, [{ text: "Reminder: Call the dentist" }]); assert.deepEqual(f.shown, ["Reminder: Call the dentist"]);
    await f.at(START + 190 * minute, f.schedules); assert.equal(f.sent.length, 1); assert.deepEqual(f.schedules.list(), []);
  } finally { f.store.close(); }
});
test("with nowhere to send it, a reminder waits, survives a restart and is said later", async () => {
  const f = fixture(); try {
    f.state.whatsapp = false; f.schedules.add({ text: "Passport", inMinutes: 1 }); await f.at(START + minute, f.schedules); await f.at(START + 2 * minute, f.schedules); assert.equal(f.shown.length, 1, "shown once, not every retry");
    f.schedules.close(); const again = f.make(); f.state.call = true; await f.at(START + 60 * minute, again); assert.equal(f.said.length, 1); assert.match(f.said[0]!, /^Reminder: Passport This was due Wednesday.*14:01/);
  } finally { f.store.close(); }
});
test("repeats follow the owner's own clock when they travel, and long-missed ones are skipped", async () => {
  const f = fixture(); try {
    const daily = f.schedules.add({ text: "Stand-up", cron: "0 8 * * 1-5" }); assert.equal(daily.next, Date.UTC(2026, 11, 24, 4, 0)); f.schedules.tick();
    f.state.zone = "Europe/London"; f.schedules.tick(); assert.equal(f.schedules.list()[0]!.next, Date.UTC(2026, 11, 24, 8, 0));
    await f.at(Date.UTC(2026, 11, 24, 8, 0), f.schedules); assert.equal(f.sent.length, 1); assert.equal(f.schedules.list()[0]!.next, Date.UTC(2026, 11, 25, 8, 0));
    await f.at(Date.UTC(2026, 11, 26, 12, 0), f.schedules); assert.equal(f.sent.length, 1, "Friday's was missed by a day"); assert.equal(f.schedules.list()[0]!.next, Date.UTC(2026, 11, 28, 8, 0), "next is Monday");
    f.schedules.cancel(daily.id); await f.at(START + 30 * day, f.schedules); assert.equal(f.sent.length, 1); assert.throws(() => f.schedules.cancel(daily.id));
  } finally { f.store.close(); }
});
test("a scheduled task runs once and tells the result; an interrupted one is never repeated", async () => {
  const f = fixture(); try {
    f.schedules.add({ text: "Summarise my jobs", inMinutes: 1, task: true }); await f.at(START + minute, f.schedules); await f.at(START + 2 * minute, f.schedules); assert.deepEqual(f.ran, ["Summarise my jobs"]);
    f.finish("Two jobs are running."); await sleep(5); assert.deepEqual(f.sent, [{ text: "Two jobs are running." }]);
    f.schedules.add({ text: "Restart the server", inMinutes: 1, task: true }); await f.at(START + 4 * minute, f.schedules); assert.equal(f.ran.length, 2); f.schedules.close();
    await f.at(START + 5 * minute, f.make()); assert.equal(f.ran.length, 2); assert.match(f.sent[1]!.text, /interrupted.*Check/);
  } finally { f.store.close(); }
});
test("someone else's reminder goes only to them, and bad times are refused", async () => {
  const f = fixture(); try {
    f.state.call = true; f.schedules.add({ text: "Pick up kids", inMinutes: 1, to: "2@s" }); await f.at(START + minute, f.schedules); assert.deepEqual(f.said, []); assert.deepEqual(f.shown, []); assert.deepEqual(f.sent, [{ text: "Reminder: Pick up kids", to: "2@s" }]);
    for (const bad of [{ at: "2026-12-23T09:00" }, { at: "tomorrow" }, { at: "2026-12-24T09:00Z" }, { cron: "* * * * *" }, { cron: "0 0 30 2 *" }, { cron: "nonsense" }, { inMinutes: 0 }, {}, { inMinutes: 5, cron: "0 8 * * *" }]) assert.throws(() => f.schedules.add({ text: "x", ...bad }), JSON.stringify(bad));
    f.state.zone = undefined; assert.throws(() => f.schedules.add({ text: "x", at: "2026-12-24T09:00" }), /time zone/); assert.ok(f.schedules.add({ text: "x", inMinutes: 5 }));
  } finally { f.store.close(); }
});
