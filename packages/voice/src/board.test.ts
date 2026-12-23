import assert from "node:assert/strict";
import { test } from "node:test";
import { Store } from "@thea/db";
import type { Update } from "@thea/shared";
import { board } from "./board.js";
import { VoiceService } from "./index.js";

test("boards are checked and kept short enough to read on a webcam", () => {
  assert.deepEqual(board({ kind: "list", title: " Agenda ", items: ["Budget", { text: "Hiring", done: true }] }), { kind: "list", title: "Agenda", items: [{ text: "Budget" }, { text: "Hiring", done: true }] });
  assert.deepEqual(board({ kind: "timer", seconds: 300 }, 1000), { kind: "timer", ends: 301_000 }); assert.deepEqual(board({ kind: "number", value: 42 }), { kind: "number", value: "42" });
  assert.deepEqual(board({ kind: "diagram", boxes: ["App", "Server"], arrows: [{ from: "App", to: "Server" }] }), { kind: "diagram", boxes: ["App", "Server"], arrows: [{ from: 0, to: 1 }] });
  for (const bad of [null, {}, { kind: "video" }, { kind: "list", items: [] }, { kind: "list", items: Array(9).fill("x") }, { kind: "note", text: "x".repeat(281) }, { kind: "timer", seconds: 1 }, { kind: "table", rows: [["a", "b"], ["c"]] }, { kind: "diagram", boxes: ["A", "A"] }, { kind: "diagram", boxes: ["A", "B"], arrows: [{ from: "A", to: "C" }] }]) assert.throws(() => board(bad), JSON.stringify(bad));
});
test("drawing works only in meeting mode with the switch on, and nothing outlives the meeting", async () => {
  const store = new Store(":memory:"), shown: unknown[] = [], voice = new VoiceService(store, { async open() { return { answer: "v=0", send() {}, async close() {} }; } }, (update: Update) => { if (update.type === "board") shown.push(update.data); }, 5000, undefined, () => {}, { rotateMs: 60_000 }), note = { kind: "note", text: "Hello" };
  try {
    assert.throws(() => voice.draw(note), /only works during a call/); await voice.open("a", "me", "v=0", false, { drawing: true }); assert.equal(voice.mayDraw(), false); assert.throws(() => voice.draw(note), /meeting mode/);
    voice.setMeeting("a", "me", true); assert.throws(() => voice.draw(note), /switched off/); voice.setMeeting("a", "me", true, true); assert.equal(voice.mayDraw(), true); voice.draw(note); assert.deepEqual(voice.board, note);
    assert.throws(() => voice.clearBoard("a", "someone else")); voice.clearBoard("a", "me"); assert.equal(voice.board, undefined); voice.draw(note); voice.setMeeting("a", "me", true, false); assert.equal(voice.board, undefined, "switching it off takes it down");
    voice.setMeeting("a", "me", true, true); voice.draw(note); voice.setMeeting("a", "me", false, true); assert.equal(voice.board, undefined, "so does leaving meeting mode"); assert.equal(voice.mayDraw(), false);
    voice.setMeeting("a", "me", true, true); voice.draw(note); await voice.close("a", "me"); assert.equal(voice.board, undefined, "and ending the call"); assert.equal(shown.at(-1), null); assert.equal(shown.filter(Boolean).length, 4);
  } finally { await voice.shutdown(); store.close(); }
});
