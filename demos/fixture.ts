// A made-up Thea for filming: the real server and database with sample data, no brain, board or cloud.
// The app connects to 4383; the film crew changes things by posting to 4384.
import { SignIns } from "../packages/brain/src/signin.js";
import { ModelRuntime } from "@earendil-works/pi-coding-agent";
import { once } from "node:events"; import { mkdirSync, writeFileSync } from "node:fs"; import { mkdtemp, rm } from "node:fs/promises"; import { createServer } from "node:http"; import { tmpdir } from "node:os"; import { join, resolve } from "node:path"; import { randomUUID } from "node:crypto";
import { createApp } from "../apps/server/src/app.js"; import { Updates, type Step } from "../apps/server/src/updates.js"; import { foundryTransport } from "@thea/voice"; import { Store } from "@thea/db"; import { marker, type BoardTask } from "@thea/vikunja";
// The sign-in screens are real, but use an empty place of their own rather than this machine's accounts.
const demoSignIns = new SignIns(() => ModelRuntime.create({ authPath: tmpdir() + "/thea-film-auth.json", modelsPath: null })), realList = demoSignIns.list.bind(demoSignIns);
demoSignIns.list = async () => ({ ...await realList(), accounts: [{ id: "anthropic", name: "Anthropic", models: 16, removable: true }, { id: "github-copilot", name: "GitHub Copilot", models: 26, removable: true }] });
const shop = "/tmp/blue-kiln"; mkdirSync(shop, { recursive: true });
const dir = await mkdtemp(join(tmpdir(), "thea-film-")), tasks: BoardTask[] = [], releases = join(dir, ".local/releases"); mkdirSync(join(releases, "requests"), { recursive: true });
const beat = setInterval(() => writeFileSync(join(releases, "heartbeat.json"), JSON.stringify({ time: Date.now() })), 1000);
let phone: { status(state: string, message?: string): void; qr(value: string): void } | undefined, online = true;
let brain = { state: "ready", model: "gpt-6-luna", thinking: "low", login: "verified" }, said: (health: unknown) => void = () => {};
/** What the brain answers in the recorded calls. */
const answers: [RegExp, string][] = [
  [/refund|leave them out/i, "Done. The worker is leaving refunds out, and it is running again."],
  [/remind|printer/i, "Reminder set for four this afternoon: call the printer about the labels."],
  [/remember|prefer|morning meeting/i, "Saved to memory: she prefers morning meetings."],
  [/draw|sketch|whiteboard|diagram/i, "It is on the whiteboard."],
  [/job|status|work|doing|launch/i, "The link check is nearly done: 38 of 52 pages, one broken link so far. The invoice export needs a decision: 41 invoices were refunded. Include them, or leave them out?"],
];
// Last night's backup worked, and must be on record before she starts.
{ const before = new Store(join(dir, "film.db")); before.db.prepare("INSERT INTO settings(key,value) VALUES('backup',?)").run(JSON.stringify({ last: Date.now() - 3600_000 })); before.close(); }
let step: Step | undefined; const latest = { version: "0.5.0", commit: "", date: new Date().toISOString(), api: 1, sums: "", from: "" };
const app = createApp({
  version: "0.4.0", updates: (store, timezone) => new Updates(store, { version: "0.4.0", downloads: "", timezone, look: async () => latest, updater: { step: () => step, async start() { step = { version: "0.5.0", state: "preparing", time: Date.now() }; } } }),
  dbPath: join(dir, "film.db"), iconsDir: resolve(".local/icons"), repos: { site: dir }, voicePolicy: {}, autonomy: { enabled: true, intervalMs: 0 },
  whatsapp: { dir, first: { enabled: true, allow: ["447700900123"] } },
  whatsappTransport: { async open(events) { phone = events as never; events.status("connected"); return undefined as never; }, connected: () => online, account: () => "447700900456", messageId: () => randomUUID(), async send() {}, async close() {} } as never,
  boardAdapter: { async list() { return tasks; }, async create(job: { id: string; title: string; prompt: string }) { const id = tasks.length + 1; tasks.push({ id, title: job.title, description: marker(job.id) + "\n" + job.prompt, project_id: 1, done: false } as BoardTask); return id; }, async sync() {}, column() { return undefined; } } as never,
  transport: foundryTransport(process.env.THEA_FOUNDRY_ENDPOINT || "https://example.openai.azure.com", process.env.THEA_LIVE_DEPLOYMENT || "gpt-live-1.2", (process.env.THEA_AZURE_CREDENTIAL || "azure-cli") as never),
  evolution: { home: dir, source: dir, dbPath: join(dir, "film.db"), port: 4383 },
  backups: { source: { home: dir, dbPath: join(dir, "film.db") }, defaults: { account: "mayabackups", recipient: "age1film" }, vault: () => { throw new Error("film"); } } as never,
  live: { defaults: { foundryEndpoint: "https://maya-voice.openai.azure.com", voiceModel: "gpt-live-1.2", azureSignIn: "azure-cli", voiceIdleMinutes: 2, brainModel: "gpt-6-luna", brainThinking: "low", workersEnabled: true, workerModel: "gpt-6.1-sol", workerThinking: "high", workerLimit: 2, autonomyEnabled: true, autonomyPerHour: 120 }, signIns: demoSignIns, accounts: async () => [{ id: "github-copilot", name: "GitHub Copilot", models: ["claude-opus-5.6", "gpt-6-luna", "gpt-6.1-sol"].map(id => ({ id: "github-copilot/" + id, name: id })) }, { id: "anthropic", name: "Anthropic", models: [{ id: "anthropic/claude-opus-5.5", name: "Claude Opus 5.5" }, { id: "anthropic/claude-haiku-5.5", name: "Claude Haiku 5.5" }] }], full: (id: string) => id && !id.includes("/") ? "github-copilot/" + id : id, async checkVoice() {} } as never,
  brainFactory: ((_a: unknown, changed: (health: unknown) => void) => { said = changed; return { async ask(request: { text: string; meeting?: boolean }) { if (!request.text.startsWith("Background event")) console.log("ASKED", JSON.stringify({ text: request.text, meeting: request.meeting })); return { status: "answered", answer: answers.find(([words]) => words.test(request.text))?.[1] ?? "Done." }; }, async cancel() {}, health: () => brain, async shutdown() {} }; }) as never,
});
app.server.listen(4383, "127.0.0.1"); await once(app.server, "listening");
const make = (title: string, prompt: string) => app.jobs.create({ title, cwd: shop, prompt } as never, title), start = () => app.jobs.claim(5), sql = app.store.db;
const finished: [string, string, string][] = [["Compress the product photos", "Make every photo load fast without looking worse.", "Made 214 photos 68% smaller. The originals are in photos/original."], ["Compare three courier prices", "Find the cheapest tracked courier for parcels under two kilos.", "Couriers compared. Swift is cheapest at £3.10; notes are in couriers.md."], ["Fix the broken contact form", "Messages from the contact page are not arriving.", "The form posted to an old address. Fixed, tested with two messages, committed as 4c1f9d2."], ["Update the opening hours", "Christmas opening hours, on every page.", "Changed on all six pages and checked on a phone-sized screen."], ["Weekly sales summary", "Summarise last week's sales.", "Sales up 12% on last week. Best seller: the blue mug."]];
for (const [title, prompt, result] of finished) { const job = await make(title, prompt); start(); app.jobs.finish(job.id, result); }
const ask = await make("Export invoices for the accountant", "Export this year's invoices as one spreadsheet for the accountant."); start(); app.jobs.question(ask.id, "Forty-one invoices were refunded. Should I include them, or leave them out?");
const live = await make("Check every link before the launch", "Open every page of the shop and check each link and picture."); start(); app.jobs.transition(live.id, "running" as never, "Checked 38 of 52 pages. One broken link so far, on the about page.");
await make("Write alt text for new photos", "Describe each new product photo for people who cannot see it.");
let at = Date.now() - 27 * 3600_000; const talk = (speaker: string, text: string, gap = 40_000) => { app.store.turn("film", speaker as never, randomUUID(), text, true); at += gap; sql.prepare("UPDATE turns SET time=? WHERE rowid=(SELECT max(rowid) FROM turns)").run(at); };
try { talk("user", "Morning. What's on today?"); talk("assistant", "Two things. The photographer comes at eleven, and the link check is still running. Thirty-eight of fifty-two pages so far."); talk("user", "Can you compare courier prices for small parcels?"); talk("assistant", "I'll have a worker look at three of them. I'll tell you what it finds."); at = Date.now() - 3 * 3600_000; talk("assistant", "The couriers are compared. Swift is cheapest, at three pounds ten."); talk("user", "Great, use Swift. And sketch how an order moves through the shop."); talk("assistant", "It's on the whiteboard."); } catch (error) { console.log("turn times:", (error as Error).message); }
const order = { title: "How an order moves through the shop", boxes: [{ id: "customer", label: "Customer", icon: "user" }, { id: "site", label: "Shop website", color: "blue" }, { id: "pay", label: "Payment", icon: "logo:stripe" }, { id: "stock", label: "In stock?", shape: "diamond", color: "yellow" }, { id: "pack", label: "Pack it", icon: "package", color: "green" }, { id: "swift", label: "Swift courier", icon: "truck", color: "orange" }, { id: "email", label: "Say sorry", icon: "mail", color: "red" }], arrows: [{ from: "customer", to: "site" }, { from: "site", to: "pay" }, { from: "pay", to: "stock" }, { from: "stock", to: "pack", label: "yes" }, { from: "stock", to: "email", label: "no", dashed: true }, { from: "pack", to: "swift" }] };
app.whiteboard.put(order);
app.identity.setTimezone("Europe/London"); app.identity.setName("Maya"); for (const [text, kind] of [["Runs a small pottery shop called Blue Kiln", "owner"], ["Is vegetarian", "owner"], ["Prefers short answers without waffle", "preference"], ["Her brother Tom does the photography", "person"], ["New shop website launches on 9 January", "project"]] as const) app.identity.remember(text, kind);
app.schedules.add({ text: "Call the printer about the labels", inMinutes: 95 } as never); app.schedules.add({ text: "Tell me what sold yesterday", cron: "0 8 * * 1-5", task: true } as never); app.schedules.add({ text: "Water the plants in the studio", cron: "0 18 * * 5" } as never);
const release = (goal: string, state: string, more: object = {}, ago = 0) => { const id = randomUUID(); writeFileSync(join(releases, "requests", id + ".json"), JSON.stringify({ id, jobId: id, goal, state, created: Date.now() - ago, commit: "8e31b7c2f4d9a6e5b1c0d3f2a7e8b9c4d5e6f7a8", tests: { passed: true, command: "yarn check" }, trial: { passed: true, schemaCompatible: true }, protected: {}, dbPath: "", port: 4383, source: dir, ...more })); return id; };
release("Say the weekday when reading out a reminder", "ready", { diff: "packages/schedule/src/index.ts      | 6 ++++--\npackages/schedule/src/index.test.ts | 9 +++++++++\n2 files changed, 13 insertions(+), 2 deletions(-)" }); release("Shorten how I announce finished jobs", "live", { approvedBy: "thea", reason: "Small, tested, and it is what Maya asked for." }, 86400_000); release("Read long lists more slowly", "rolled_back", { approvedBy: "thea", reason: "Tested.", error: "The new version did not start in time, so the previous one was put back." }, 3 * 86400_000);
const control = createServer(async (req, res) => {
  let text = ""; for await (const part of req) text += part; const data = text ? JSON.parse(text) : {}, path = req.url!.slice(1); let out: unknown = "ok";
  try {
    if (path === "board") app.whiteboard.put(Object.keys(data).length ? data : order); else if (path === "board-on") app.whiteboard.turn(data.on); else if (path === "wipe") app.whiteboard.clear();
    else if (path === "turn") app.store.turn("film", data.speaker, data.key ?? randomUUID(), data.text, true);
    else if (path === "progress") app.jobs.transition(live.id, "running" as never, data.text); else if (path === "finish") app.jobs.finish(live.id, data.text); else if (path === "remember") app.identity.remember(data.text, data.kind);
    else if (path === "whatsapp") { online = data.state === "connected"; phone?.status(data.state); if (data.state === "pairing") phone?.qr("2@" + randomUUID() + randomUUID() + randomUUID() + ",film," + randomUUID()); }
    else if (path === "update") step = data.state ? { version: "0.5.0", time: Date.now(), ...data } : undefined;
    else if (path === "brain") { brain = { ...brain, state: data.state }; said(brain); } else if (path === "call") app.voice.status = data; else if (path === "style") app.server.emit("x");
    else out = "unknown";
  } catch (error) { out = (error as Error).message; } res.end(JSON.stringify(out)); if (out !== "ok") console.log("CONTROL", path, out);
}).listen(4384, "127.0.0.1");
// Self-updates ask her for reviews; here nobody is home to do them.
await new Promise(yes => setTimeout(yes, 4000)); sql.prepare("UPDATE approvals SET status='dismissed'").run();
console.log("film set ready on 4383");
await new Promise<void>(yes => { process.once("SIGTERM", yes); process.once("SIGINT", yes); }); clearInterval(beat); control.close(); await app.close(); await rm(dir, { recursive: true, force: true }); process.exit(0);
