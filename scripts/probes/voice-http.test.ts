import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:net";
import { request } from "node:http";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

test("voice HTTP probe boots, enforces localhost/nonce and rejects invalid SDP without calling Azure", { timeout: 15_000 }, async () => {
  const temp = await mkdtemp(join(tmpdir(), "thea-voice-http-"));
  const reservation = createServer();
  reservation.listen(0, "127.0.0.1");
  await once(reservation, "listening");
  const port = (reservation.address() as { port: number }).port;
  await new Promise<void>(resolve => reservation.close(() => resolve()));
  const child = spawn(process.execPath, [
    "--import", import.meta.resolve("tsx"), fileURLToPath(new URL("./voice.ts", import.meta.url)),
  ], {
    cwd: temp,
    env: { ...process.env, THEA_PROBE_PORT: String(port), THEA_FOUNDRY_ENDPOINT: "https://example.invalid", THEA_LIVE_DEPLOYMENT: "probe" },
    stdio: ["ignore", "pipe", "ignore"],
  });
  const exited = once(child, "exit");
  try {
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("Voice probe did not start")), 8000);
      child.on("error", error => { clearTimeout(timer); reject(error); });
      child.once("exit", () => { clearTimeout(timer); reject(new Error("Voice probe exited before readiness")); });
      child.stdout.on("data", data => {
        if (data.toString().includes("Voice probe:")) { clearTimeout(timer); resolve(); }
      });
    });
    const base = "http://127.0.0.1:" + port;
    const page = await fetch(base);
    assert.equal(page.status, 200);
    const html = await page.text();
    assert.ok(!html.includes("__NONCE__"));
    assert.ok(!html.includes("Authorization: Bearer"));
    const nonce = html.match(/"X-Thea-Probe": "([a-f0-9-]+)"/)?.[1];
    assert.ok(nonce);
    // Node's fetch normalises Host; use a raw HTTP request to exercise rebinding protection.
    const hostileStatus = await new Promise<number>((resolve, reject) => {
      request(base, { headers: { Host: "attacker.invalid" } }, response => {
        response.resume();
        response.once("end", () => resolve(response.statusCode!));
      }).on("error", reject).end();
    });
    assert.equal(hostileStatus, 403);
    const forbidden = await fetch(base + "/connect", { method: "POST", body: "v=0" });
    assert.equal(forbidden.status, 403); await forbidden.text();
    const headers = { "X-Thea-Probe": nonce };
    const invalid = await fetch(base + "/connect", { method: "POST", headers, body: "not SDP" });
    assert.equal(invalid.status, 400); await invalid.text();
    const closed = await fetch(base + "/close", { method: "POST", headers });
    assert.equal(closed.status, 200); await closed.text();
    const report = JSON.parse(await readFile(join(temp, ".local/probes/voice.json"), "utf8"));
    assert.equal(report.attachedEver, false);
    assert.equal(report.replied, 0);
    assert.deepEqual(report.counts, {});
  } finally {
    child.kill("SIGTERM");
    const force = setTimeout(() => child.kill("SIGKILL"), 2000);
    await exited;
    clearTimeout(force);
    await rm(temp, { recursive: true, force: true });
  }
});
