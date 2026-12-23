import assert from "node:assert/strict";
import { test } from "node:test";
import { checkFoundry } from "./transport.js";

const check = (status: number, code?: string) => checkFoundry("https://x.openai.azure.com", "live", "azure-cli", (async () => new Response(JSON.stringify(code ? { error: { code } } : {}), { status })) as typeof fetch, async () => "token");
test("a Foundry address is checked without a call, and says exactly what is wrong", async () => {
  await check(400, "invalid_offer"); await check(429);
  await assert.rejects(check(400, "InvalidRequestBody"), /no deployment called live/); await assert.rejects(check(400, "OperationNotSupported"), /cannot hold live voice/); await assert.rejects(check(403), /not allowed/); await assert.rejects(check(500), /500/); await assert.rejects(check(200), /did not accept/);
  await assert.rejects(checkFoundry("https://x.openai.azure.com", "live", "azure-cli", (async () => { throw new Error(); }) as typeof fetch, async () => "token"), /No Foundry resource/); await assert.rejects(checkFoundry("https://x.openai.azure.com", "live", "azure-cli", fetch, async () => { throw new Error(); }), /az login/);
});
