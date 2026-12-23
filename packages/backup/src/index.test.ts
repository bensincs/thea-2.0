import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdir, mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { generateX25519Identity, identityToRecipient } from "age-encryption";
import { Store } from "@thea/db";
import { backUp, Backups, decrypt, NightlyBackup, unpack, Vault } from "./index.js";

test("a backup is unreadable in storage, restores completely, and leaves the logins out", async () => {
  const home = await mkdtemp(join(tmpdir(), "thea-backup-")), dbPath = join(home, ".local/thea.db"), blobs = new Map<string, Uint8Array>();
  await mkdir(join(home, ".local/vikunja"), { recursive: true }); for (const name of ["brain", "whatsapp", "tailscale"]) await mkdir(join(home, ".local", name));
  await writeFile(join(home, ".env"), "SECRET=marmalade"); await writeFile(join(home, ".local/brain/s.jsonl"), "history"); await writeFile(join(home, ".local/whatsapp/creds.json"), "LOGIN"); await writeFile(join(home, ".local/tailscale/state"), "LOGIN");
  const store = new Store(dbPath); store.turn("s", "user", "1", "Remember marmalade", true); const board = new Store(join(home, ".local/vikunja/vikunja.db")); board.close();
  const vault = new Vault("test", async () => "token", (async (url: string, init: RequestInit) => {
    const name = new URL(url).pathname.replace("/backups", "").slice(1); assert.equal(new Headers(init.headers).get("Authorization"), "Bearer token");
    if (init.method === "PUT") { if (blobs.has(name)) return new Response("", { status: 409, headers: { "x-ms-error-code": "BlobAlreadyExists" } }); blobs.set(name, init.body as Uint8Array); return new Response("", { status: 201 }); }
    return name ? new Response(blobs.get(name) as BodyInit) : new Response([...blobs.keys()].map(key => `<Name>${key}</Name>`).join(""));
  }) as typeof fetch);
  try {
    const key = await generateX25519Identity(), recipient = await identityToRecipient(key), { name } = await backUp({ home, dbPath }, vault, recipient, Date.UTC(2026, 11, 24)); assert.equal(name, "thea-2026-12-24-00-00-00.tgz.age"); assert.deepEqual(await vault.list(), [name]);
    await assert.rejects(backUp({ home, dbPath }, vault, recipient, Date.UTC(2026, 11, 24)), /409 BlobAlreadyExists/, "never overwrites"); assert.equal(Buffer.from(blobs.get(name)!).includes("marmalade"), false);
    await assert.rejects(decrypt(await vault.get(name), await generateX25519Identity()), "the wrong key opens nothing");
    const to = join(home, "restored"), result = await unpack(await decrypt(await vault.get(name), key), to); assert.equal(result.turns, 1); assert.equal(await readFile(join(to, "thea/env"), "utf8"), "SECRET=marmalade"); assert.deepEqual((await readdir(join(to, "thea"))).sort(), ["about.json", "brain", "env", "thea.db", "vikunja"]);
    await assert.rejects(unpack(new Uint8Array(), to), /empty folder/); assert.deepEqual((await readdir(join(home, ".local"))).filter(file => file.startsWith("backup-")), [], "no readable copy is left behind");
    // Anyone with the standard tool can open one, even without Thea.
    let age = true; try { execFileSync("age", ["--version"], { stdio: "ignore" }); } catch { age = false; }
    if (age) { await writeFile(join(home, "key"), key); await writeFile(join(home, "b.age"), blobs.get(name)!); assert.ok(execFileSync("sh", ["-c", "age -d -i key b.age | tar -tz"], { cwd: home }).toString().includes("thea/thea.db")); }
  } finally { store.close(); await rm(home, { recursive: true, force: true }); }
});
test("once a night on the owner's clock, retrying hourly and speaking up once a day", async () => {
  const store = new Store(":memory:"), warnings: string[] = []; let now = Date.UTC(2026, 11, 23, 20), works = true, made = 0; const hour = 3600_000;
  const make = () => new NightlyBackup(store, async () => { made++; if (!works) throw new Error("Azure storage answered 403"); }, () => "Asia/Dubai", text => warnings.push(text), () => {}, () => now);
  try {
    let nightly = make(); await nightly.tick(); await nightly.tick(); assert.equal(made, 1); now = Date.UTC(2026, 11, 23, 22, 59); await nightly.tick(); assert.equal(made, 1); now = Date.UTC(2026, 11, 23, 23, 1); await nightly.tick(); assert.equal(made, 2, "3:01 in Dubai");
    nightly = make(); await nightly.tick(); assert.equal(made, 2, "a restart does not repeat it"); works = false; now += 24 * hour;
    for (let i = 0; i < 6; i++) { await nightly.tick(); await nightly.tick(); now += hour; } assert.equal(made, 8); assert.equal(warnings.length, 1); assert.match(warnings[0]!, /last good one was 24 December 2026.*403/); assert.equal(nightly.health().state, "failing");
    works = true; await nightly.tick(); assert.equal(nightly.health().state, "ok");
  } finally { store.close(); }
});
test("set up from the app: proved before it is saved, and the key is handed over once", async () => {
  const home = await mkdtemp(join(tmpdir(), "thea-backup-")); await mkdir(join(home, ".local")); const store = new Store(join(home, ".local/thea.db")), blobs = new Map<string, Uint8Array>(); let blocked = true;
  const vault = (account: string) => new Vault(account, async () => "t", (async (url: string, init: RequestInit) => { if (blocked) return new Response("", { status: 403, headers: { "x-ms-error-code": "AuthorizationFailure" } }); const name = new URL(url).pathname; if (init.method === "PUT") { blobs.set(name, init.body as Uint8Array); return new Response("", { status: 201 }); } return new Response(blobs.get(name) as BodyInit); }) as typeof fetch);
  const make = () => new Backups(store, { home, dbPath: join(home, ".local/thea.db") }, vault, {}, () => "UTC", () => {});
  try {
    const backups = make(); assert.deepEqual([backups.view().state, backups.view().ready], ["off", false]); assert.throws(() => backups.turn(true), /storage account first/);
    await assert.rejects(backups.setup("mystore"), /refused this server's network/); assert.equal(make().view().ready, false, "nothing is saved when it does not work"); await assert.rejects(backups.setup("Not A Name!"), /3 to 24/);
    blocked = false; const key = await backups.setup(" MyStore "); assert.match(key, /^AGE-SECRET-KEY-1/); assert.equal(backups.view().account, "mystore"); assert.equal(backups.view().state, "ok");
    for (const table of ["settings", "decisions"]) assert.equal(JSON.stringify(store.db.prepare("SELECT * FROM " + table).all()).includes("SECRET-KEY"), false, "the key is never kept");
    await new Promise(yes => setTimeout(yes, 1100)); await backups.now(); assert.equal(blobs.size, 2); await decrypt(blobs.get([...blobs.keys()][1]!)!, key);
    blocked = true; await new Promise(yes => setTimeout(yes, 1100)); await assert.rejects(backups.now(), /network/); assert.equal(backups.view().state, "failing"); backups.turn(false); assert.equal(make().view().state, "off"); await assert.rejects(backups.now(), /off/);
  } finally { store.close(); await rm(home, { recursive: true, force: true }); }
});
