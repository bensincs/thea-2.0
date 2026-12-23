import { test } from "node:test";
import assert from "node:assert/strict";
import { SessionSlot } from "./session-slot.js";

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (error: Error) => void;
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}

test("disconnect during creation releases the late session exactly once", async () => {
  const opening = deferred<object>();
  let released = 0;
  const slot = new SessionSlot<object>(async () => { released++; });
  const result = slot.open(() => opening.promise);
  const rejection = assert.rejects(result, /cancelled/);
  const close = slot.close();
  assert.equal(slot.close(), close);
  assert.equal(slot.busy, true);
  await assert.rejects(slot.open(async () => ({})), /already/);
  opening.resolve({});
  await Promise.all([close, rejection]);
  assert.equal(released, 1);
  assert.equal(slot.busy, false);
});
test("a session retains its slot until close completes", async () => {
  const closing = deferred<void>();
  const slot = new SessionSlot<object>(() => closing.promise);
  await slot.open(async () => ({}));
  await assert.rejects(slot.open(async () => ({})), /already/);
  const close = slot.close();
  await assert.rejects(slot.open(async () => ({})), /already/);
  closing.resolve();
  await close;
  await slot.open(async () => ({}));
  await slot.close();
  assert.equal(slot.busy, false);
});
test("failed creation releases its reservation without claiming success", async () => {
  const slot = new SessionSlot<object>(async () => { assert.fail("Nothing was created"); });
  await assert.rejects(slot.open(async () => { throw new Error("Provider failed"); }), /Provider failed/);
  assert.equal(slot.busy, false);
  await slot.close();
});
test("failed creation and concurrent close both settle", async () => {
  const opening = deferred<object>();
  const slot = new SessionSlot<object>(async () => { assert.fail("Nothing was created"); });
  const result = slot.open(() => opening.promise);
  const rejection = assert.rejects(result, /Provider failed/);
  const close = slot.close();
  opening.reject(new Error("Provider failed"));
  await Promise.all([rejection, close]);
  assert.equal(slot.busy, false);
});
test("close errors are reported and do not permanently occupy the slot", async () => {
  const slot = new SessionSlot<object>(async () => { throw new Error("Close failed"); });
  await slot.open(async () => ({}));
  await assert.rejects(slot.close(), /Close failed/);
  assert.equal(slot.busy, false);
});
