import { test } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { verifySignature } from "./webhook.js";

test("Vikunja verifies HMAC-SHA256 against raw bytes, not re-serialized JSON", () => {
  const raw = Buffer.from('{ "event_name": "task.created", "text": "é" }\n');
  const signature = createHmac("sha256", "test-secret").update(raw).digest("hex");
  assert.equal(verifySignature(raw, signature, "test-secret"), true);
  assert.equal(verifySignature(raw, signature.toUpperCase(), "test-secret"), true);
  assert.equal(verifySignature(Buffer.from(JSON.stringify(JSON.parse(raw.toString()))), signature, "test-secret"), false);
  assert.equal(verifySignature(raw, signature, "other-secret"), false);
});
test("invalid webhook signatures and absent secrets fail without throwing", () => {
  for (const signature of [undefined, "", "ab", "z".repeat(64), "a".repeat(63), "a".repeat(65), "sha256=" + "a".repeat(64)])
    assert.equal(verifySignature(Buffer.from("{}"), signature, "secret"), false);
  assert.equal(verifySignature(Buffer.from("{}"), "a".repeat(64), ""), false);
});
