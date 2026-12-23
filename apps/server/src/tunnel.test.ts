import assert from "node:assert/strict";
import { chmod, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { Tunnel } from "./tunnel.js";

test("the helper's sign-in link stays private, its address is shown, and it stops with Thea", async () => {
  const dir = await mkdtemp(join(tmpdir(), "thea-tunnel-")), binary = join(dir, "fake");
  await writeFile(binary, `#!${process.execPath}\nconst say=v=>console.log(JSON.stringify(v));say({state:"signin",url:"https://login.tailscale.com/a/x"});console.log("noise");setTimeout(()=>say({state:"running",address:"thea.example.ts.net",key:process.env.THEA_TAILSCALE_AUTHKEY,secret:process.env.OTHER_SECRET}),400);process.stdin.resume().on("end",()=>process.exit(0));`); await chmod(binary, 0o700);
  process.env.OTHER_SECRET = "x"; const tunnel = new Tunnel({ binary, dir, name: "thea", key: "k" });
  const until = async (state: string) => { for (let i = 0; i < 100 && tunnel.status().state !== state; i++) await sleep(50); assert.equal(tunnel.status().state, state); };
  try {
    tunnel.start(4310); await until("signin"); assert.match(tunnel.notice()!, /login\.tailscale\.com/); assert.equal(JSON.stringify(tunnel.health()).includes("login"), false);
    await until("running"); assert.equal(tunnel.notice(), "Tailscale: https://thea.example.ts.net"); const seen = tunnel.status() as unknown as Record<string, string>; assert.equal(seen.key, "k"); assert.equal(seen.secret, undefined, "other secrets are not passed on");
    await tunnel.close();
  } finally { delete process.env.OTHER_SECRET; await tunnel.close(); await rm(dir, { recursive: true, force: true }); }
  const missing = new Tunnel({ binary: join(dir, "gone"), dir, name: "thea" }); missing.start(1); assert.equal(missing.status().state, "off"); await missing.close();
});
