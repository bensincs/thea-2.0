import { test } from "node:test";
import assert from "node:assert/strict";
import { createLiveSession, delegationHandler, FoundrySessionError } from "./live.js";

test("one server reply per delegation, even with replay or a different event ID", () => {
  const sent: object[] = [];
  const handle = delegationHandler(event => sent.push(event));
  const event = { type: "session.delegation.created", event_id: "e1", delegation: { id: "d1" } };
  assert.equal(handle(event), true);
  assert.equal(handle(event), false);
  assert.equal(handle({ ...event, event_id: "e2" }), false);
  assert.equal(handle({ type: event.type, delegation: {} }), false);
  assert.equal(handle({ type: "session.transcript.delta", event_id: "t1" }), false);
  assert.equal(sent.length, 1);
  assert.equal((sent[0] as { delegation_id: string }).delegation_id, "d1");
});
test("Foundry receives Entra authorization and client delegation; caller gets only ID and SDP", async () => {
  let payload: Record<string, unknown> | undefined;
  const request: typeof fetch = async (input, init) => {
    assert.equal(String(input), "https://resource.openai.azure.com/openai/v1/live/sessions");
    assert.equal(new Headers(init?.headers).get("authorization"), "Bearer fake-token");
    payload = JSON.parse(String(init?.body));
    return Response.json({ session: { id: "session-id", secret: "not-forwarded" }, transport: { sdp: "answer" } });
  };
  assert.deepEqual(await createLiveSession(new URL("https://resource.openai.azure.com"), "deployment", "fake-token", "v=0", request),
    { id: "session-id", sdp: "answer" });
  assert.deepEqual(payload?.transport, { type: "webrtc", sdp: "v=0" });
  assert.deepEqual((payload?.session as { delegation: unknown }).delegation, { type: "client" });
});
test("Foundry access failures retain only status and a safe provider code", async () => {
  await assert.rejects(createLiveSession(new URL("https://resource.test"), "deployment", "token", "offer",
    async () => Response.json({ error: { code: "PermissionDenied", message: "private token detail" } }, { status: 401 })),
    error => error instanceof FoundrySessionError && error.status === 401 &&
      error.providerCode === "PermissionDenied" && !error.message.includes("private"));
});
test("Foundry failures do not expose response bodies and malformed success fails", async () => {
  await assert.rejects(createLiveSession(new URL("https://resource.test"), "deployment", "token", "offer",
    async () => new Response("sensitive provider body", { status: 401 })), error =>
      error instanceof Error && error.message.includes("401") && !error.message.includes("sensitive"));
  await assert.rejects(createLiveSession(new URL("https://resource.test"), "deployment", "token", "offer",
    async () => Response.json({})), /no session ID/);
});
