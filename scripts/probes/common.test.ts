import { test } from "node:test";
import assert from "node:assert/strict";
import { Readable } from "node:stream";
import type { IncomingMessage } from "node:http";
import { endpoint, positiveInt, readBody, required } from "./common.js";
import { benchmarkPrompt, correct, cases } from "./models.js";
import { workerIds, rexEventSummary } from "./rex-output.js";

test("configuration fails closed for missing or invalid values", () => {
  assert.throws(() => required("TOKEN", {}), /Missing TOKEN/);
  assert.equal(required("TOKEN", { TOKEN: " value " }), "value");
  for (const value of ["", "0", "-1", "1.5", "1e2", "NaN", "9007199254740992"])
    assert.throws(() => positiveInt(value, "id"));
  assert.equal(positiveInt("42", "id"), 42);
});
test("endpoints permit local HTTP, never remote HTTP or embedded credentials", () => {
  assert.equal(endpoint("http://127.0.0.1:3456/api/v1", "board").port, "3456");
  assert.equal(endpoint("https://example.test", "voice", true).protocol, "https:");
  for (const value of ["http://example.test", "https://u:p@example.test", "file:///tmp/x", "https://example.test?token=x", "https://example.test/#x"])
    assert.throws(() => endpoint(value, "url"));
  assert.throws(() => endpoint("http://localhost", "voice", true));
});
test("raw body is preserved and capped", async () => {
  const raw = Buffer.from(' { "text": "é" }\n');
  assert.deepEqual(await readBody(Readable.from([raw.subarray(0, 3), raw.subarray(3)]) as IncomingMessage), raw);
  await assert.rejects(readBody(Readable.from([Buffer.alloc(10)]) as IncomingMessage, 9), /too large/);
});
test("benchmark tells the model which keys are required without giving it answers", () => {
  const prompt = benchmarkPrompt(cases[0]!);
  assert.ok(prompt.includes("running, needsYou"));
  assert.ok(!prompt.includes(JSON.stringify(cases[0]!.expected)));
  assert.ok(prompt.includes("no markdown"));
});
test("benchmark checks exact structured answers, not keywords", () => {
  for (const fixture of cases) assert.equal(correct(JSON.stringify(fixture.expected), fixture.expected), true);
  assert.equal(correct('{"route":"job"}', { route: "quick" }), false);
  assert.equal(correct('The answer is {"route":"quick"}', { route: "quick" }), false);
  assert.equal(correct('{"route":"quick","extra":true}', { route: "quick" }), false);
});
test("Rex CLI envelopes are unwrapped to native program states", () => {
  assert.deepEqual(rexEventSummary({
    type: "session_event", payload: { session_id: "s1", event: {
      type: "block_event", payload: { name: "program_status_changed", payload: { record: { state: "working" } } },
    } },
  }), { type: "terminal.program_status_changed", programState: "working" });
});
test("unknown Rex events and states are not treated as job success", () => {
  assert.deepEqual(rexEventSummary(null), { type: "unknown" });
  assert.equal(rexEventSummary({ type: "block_event", payload: { name: "program_status_changed", payload: { record: { state: "success-maybe" } } } }).programState, undefined);
});
test("Rex adapter rejects missing, partial and own-pane IDs", () => {
  const sessionId = "session:00000000-0000-0000-0000-000000000001";
  const blockId = "block:00000000-0000-0000-0000-000000000002";
  const value = { session_id: sessionId, initial_windows: [{ block_ids: [blockId] }] };
  assert.deepEqual(workerIds(value, "other"), { sessionId, blockId });
  for (const bad of [null, {}, { session_id: "short" }, { ...value, initial_windows: [] }])
    assert.throws(() => workerIds(bad));
  assert.throws(() => workerIds(value, blockId), /unsafe/);
});
