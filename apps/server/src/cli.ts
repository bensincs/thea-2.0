// The `thea` command: sets up, checks, updates and removes a Thea server.
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { chmodSync, closeSync, cpSync, createReadStream, createWriteStream, existsSync, mkdirSync, mkdtempSync, openSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, symlinkSync } from "node:fs";
import { createServer } from "node:net";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline/promises";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { setTimeout as sleep } from "node:timers/promises";
import { backup, DatabaseSync } from "node:sqlite";
import { config, repo } from "./config.js";
import { accounts, providers } from "@thea/brain";
import { azure, checks, models, pi, run, workers, type Check, type Health } from "./checks.js";
import { readEnv, writeEnv } from "./env.js";
import { createBackupStorage, createVoice, findVoice, type VoiceModel } from "./foundry.js";
import { foreign, inside, installed, removeUnits, restart, service, start, stop, systemctl, writeUnits } from "./service.js";
import { latest, newer, pick, release } from "./version.js";
import { note } from "./updates.js";

/** An installed copy lives in HOME/versions/1.2.3, with HOME/current pointing at the one in use. */
const packaged = basename(dirname(repo.replace(/\/$/, ""))) === "versions";
const root = resolve(repo), home = resolve(process.env.THEA_HOME || (packaged ? join(root, "../..") : root)), envFile = join(home, ".env");
if (!process.env.THEA_PI && existsSync(join(root, "bin/pi"))) process.env.THEA_PI = join(root, "bin/pi");
const say = (text = "") => process.stdout.write(text + "\n");
// Piped into something like head, which stops reading early.
process.stdout.on("error", () => process.exit());
class Stop extends Error {}
const paint = (code: number, text: string) => process.stdout.isTTY ? `\u001b[${code}m${text}\u001b[0m` : text;

/** Also works when the installer itself came through a pipe. */
async function ask(question: string): Promise<string | undefined> {
  if (process.env.THEA_YES) return undefined;
  let input = process.stdin as NodeJS.ReadableStream; let tty: ReturnType<typeof createReadStream> | undefined;
  if (!process.stdin.isTTY) { try { const file = openSync("/dev/tty", "r"); closeSync(file); } catch { return undefined; } input = tty = createReadStream("/dev/tty"); }
  const line = createInterface({ input, output: process.stdout }); try { return (await line.question(question)).trim(); } finally { line.close(); tty?.destroy(); }
}
const settings = () => { const env = readEnv(envFile); return { env, port: Number(env.THEA_PORT || process.env.THEA_PORT || 4310), voice: { endpoint: env.THEA_FOUNDRY_ENDPOINT || "", model: env.THEA_LIVE_DEPLOYMENT || "", signIn: env.THEA_AZURE_CREDENTIAL || "azure-cli" } }; };
async function health(): Promise<Health | undefined> {
  try { const found = await (await fetch(`http://127.0.0.1:${settings().port}/health`, { signal: AbortSignal.timeout(3000) })).json() as Health; return typeof found.voice === "string" ? found : undefined; } catch { return undefined; }
}
/** Talks to the running server exactly as the apps do. */
async function api<T>(path: string, data?: unknown): Promise<T> {
  const at = `http://127.0.0.1:${settings().port}`, hello = await fetch(at + "/api/bootstrap"), { csrf } = await hello.json() as { csrf: string };
  const answer = await fetch(at + path, { method: data === undefined ? "GET" : "POST", headers: { "Content-Type": "application/json", "X-Thea-Csrf": csrf, Cookie: hello.headers.get("set-cookie")!.split(";")[0]! }, ...(data === undefined ? {} : { body: JSON.stringify(data) }) });
  const body = await answer.json().catch(() => ({})) as T & { error?: string }; if (!answer.ok) throw new Stop(body.error || "She did not accept that."); return body;
}
const yes = async (question: string) => /^y(es)?$/i.test(await ask(question + " [y/N] ") || "");
const show = (list: Check[]) => { for (const check of list) { say(`${check.state === "ok" ? paint(32, "✓") : check.state === "off" ? paint(33, "–") : paint(31, "✗")} ${check.name.padEnd(19)} ${check.detail}`); if (check.fix) say(`  ${"".padEnd(19)} ${paint(36, check.fix)}`); } };
/** What the Mac app saved wins over .env, so check what she will really use. */
function voiceNow() {
  const now = settings(), file = resolve(home, now.env.THEA_DB_PATH || ".local/thea.db"); if (!existsSync(file)) return now.voice;
  const db = new DatabaseSync(file, { readOnly: true });
  try { const saved = JSON.parse(String(db.prepare("SELECT value FROM settings WHERE key='live'").get()?.value || "{}")); return { endpoint: saved.foundryEndpoint || now.voice.endpoint, model: saved.voiceModel || now.voice.model, signIn: saved.azureSignIn || now.voice.signIn }; } catch { return now.voice; } finally { db.close(); }
}
async function doctor() {
  let broken = false; try { config({ ...process.env, ...readEnv(envFile), THEA_HOME: home }); } catch (error) { broken = true; show([{ id: "settings", name: "Settings", state: "fail", detail: error instanceof Error ? error.message : "Not valid.", fix: `Edit ${envFile}` }]); }
  const list = await checks({ home, voice: voiceNow(), health: await health(), start: packaged ? "thea start" : "yarn start" }); show(list);
  return !broken && list.every(check => check.state !== "fail");
}

const free = (port: number) => new Promise<boolean>(done => { const server = createServer(); server.once("error", () => done(false)); server.listen(port, "127.0.0.1", () => server.close(() => done(true))); });
async function freePort(from: number, taken: number[] = []) { for (let port = from; port < from + 200; port++) if (!taken.includes(port) && await free(port)) return port; throw new Stop(`No free port was found from ${from}.`); }

async function signedIn() { const account = await azure(run); if (account.state !== "ok") throw new Stop(`${account.detail} ${account.fix}`); }
async function region() { return (await ask("Azure region [swedencentral]: ")) || "swedencentral"; }
async function chooseVoice(again = false): Promise<VoiceModel | undefined> {
  say("Looking for a live voice model in your Azure subscription…"); const found = await findVoice(run);
  if (found.length === 1 && !again) { say(`Using ${found[0]!.deployment} in ${found[0]!.account}.`); return found[0]; }
  if (found.length) {
    found.forEach((item, i) => say(`  ${i + 1}. ${item.deployment} in ${item.account}`)); say(`  ${found.length + 1}. Create a new one`);
    const answer = Number(await ask(`Which one? 1 to ${found.length + 1}, or Enter for no change: `)); if (found[answer - 1]) return found[answer - 1]; if (answer !== found.length + 1) return undefined;
  } else { say("There is none yet."); if (!await yes("Create one now? You pay Azure only for the calls you make.")) return undefined; }
  return createVoice(run, root, await region());
}
async function keepVoice(found: VoiceModel) {
  writeEnv(envFile, { THEA_FOUNDRY_ENDPOINT: found.endpoint, THEA_LIVE_DEPLOYMENT: found.deployment });
  // Running, she tries it first and uses it from the next call. New permissions can take Azure a few minutes.
  if (await health()) for (let tries = 0; ; tries++) try { await api("/api/settings", { foundryEndpoint: found.endpoint, voiceModel: found.deployment }); break; } catch (error) { if (tries >= 20 || !/not allowed/.test(String(error))) throw error; if (!tries) say("Waiting for Azure to allow it…"); await sleep(15_000); }
  say(`Voice: ${found.deployment} in ${found.account}.`);
}
async function setUpBackups() {
  if (!await health()) throw new Stop(`Start her first: ${service} start`);
  const now = await api<{ ready: boolean; enabled: boolean; account: string }>("/api/backup");
  if (now.ready && !await yes(`Backups already go to ${now.account}. Start again with new storage and a new recovery key?`)) { if (!now.enabled) { await api("/api/backup", { enabled: true }); say("Backups are on."); } return; }
  const typed = await ask("Storage account to use, or Enter to create one: "); if (typed === undefined) throw new Stop("This needs answers, so run it in a terminal.");
  const account = typed || await createBackupStorage(run, root, await region()); if (!account) { say("Nothing changed."); return; }
  say("Making the first backup and a test restore…"); let key = "";
  for (let tries = 0; !key; tries++) try { key = (await api<{ key: string }>("/api/backup/setup", { account })).key; } catch (error) { if (typed || tries >= 20 || !/may not write/.test(String(error))) throw error; if (!tries) say("Waiting for Azure to allow it…"); await sleep(15_000); }
  say(`\nBackups are on, every night. This is your recovery key. It is shown once, and nothing can open the backups without it:\n\n  ${paint(1, key)}\n`); await ask("Save it somewhere safe, away from this machine. Press Enter when you have: ");
}
/** Signs in through Pi, to whichever provider the owner uses. Pi keeps the sign-in, so her workers have it too. */
async function login(wanted?: string): Promise<boolean> {
  const known = await providers(); let chosen = wanted && known.find(item => item.id === wanted);
  if (wanted && !chosen) throw new Stop(`Pi does not know ${wanted}. See the list with: ${service} configure login`);
  if (!chosen) {
    const accounts = known.filter(item => item.account); say("Who do you have an account with?"); accounts.forEach((item, i) => say(`  ${i + 1}. ${item.name}`)); say(`  ${accounts.length + 1}. Another, with an API key`);
    const answer = Number(await ask(`1 to ${accounts.length + 1}, or Enter to skip: `)); chosen = accounts[answer - 1];
    if (answer === accounts.length + 1) { say(known.filter(item => !item.account).map(item => item.id).join(", ")); const name = await ask("Which one? "); chosen = known.find(item => item.id === name); if (name && !chosen) throw new Stop(`Pi does not know ${name}.`); }
    if (!chosen) return false;
  }
  return spawnSync(pi(), ["auth", "login", chosen.id, "--no-browser", ...(chosen.account ? [] : ["--api-key"])], { stdio: "inherit" }).status === 0;
}
async function board(port: number) {
  const dir = join(home, ".local/vikunja"); if (existsSync(join(dir, "thea.json"))) return;
  const { initializeBoard } = await import("@thea/vikunja"), at = await freePort(3456, [port]), proxy = await freePort(at + 1, [port]);
  say("Making her job board…"); await initializeBoard({ binary: join(root, "tools/vikunja"), dir, port: at, proxyPort: proxy, hookTarget: `http://127.0.0.1:${port}/hooks/vikunja` });
}
const link = (version: string) => { const next = join(home, "current.new"); rmSync(next, { force: true }); symlinkSync(join("versions", version), next); renameSync(next, join(home, "current")); };
function command() {
  const bin = join(homedir(), ".local/bin"), file = join(bin, service), target = join(home, "current/bin/thea"); mkdirSync(bin, { recursive: true });
  let old = ""; try { old = realpathSync(file); } catch { /* Missing, or pointing at a version that is gone. */ }
  if (old && !old.startsWith(realpathSync(home) + "/")) { say(`${file} is something else, so use ${target} instead.`); return target; }
  rmSync(file, { force: true }); symlinkSync(target, file);
  if (!(process.env.PATH || "").split(":").includes(bin)) { say(`Log in again, or use the full path for now: ${file}`); return file; } return service;
}
const mind = (now: Health) => typeof now.brain === "object" ? now.brain.state : undefined;
async function healthy(version: string, seconds: number) {
  for (const end = Date.now() + seconds * 1000; Date.now() < end; await sleep(500)) { const now = await health(); if (now?.version === version && mind(now) !== "starting") return now; }
  return undefined;
}

async function firstStart() {
  if (process.getuid?.() === 0) throw new Stop("Run this as yourself, not as root: she works with your account's files and logins.");
  const other = foreign(); if (other) throw new Stop(`${other} belongs to something else. Remove it, or set THEA_SERVICE to another name.`);
  await signedIn(); say(`Setting up Thea ${release.version}. This happens once.`);
  mkdirSync(join(home, ".local"), { recursive: true, mode: 0o700 }); chmodSync(home, 0o700);
  const running = await health(), before = readEnv(envFile), port = before.THEA_PORT ? Number(before.THEA_PORT) : await freePort(Number(process.env.THEA_PORT || 4310));
  if (before.THEA_PORT && !running && !await free(port)) throw new Stop(`Something else is using port ${port}. Stop it, or change THEA_PORT in ${envFile}.`);
  writeEnv(envFile, { THEA_PORT: before.THEA_PORT ? undefined : String(port), THEA_AZURE_CREDENTIAL: before.THEA_AZURE_CREDENTIAL ? undefined : "azure-cli", THEA_BRAIN_CWD: before.THEA_BRAIN_CWD ? undefined : homedir(), THEA_TAILSCALE: before.THEA_TAILSCALE ? undefined : process.env.THEA_TAILSCALE, THEA_TAILSCALE_NAME: before.THEA_TAILSCALE_NAME ? undefined : process.env.THEA_TAILSCALE_NAME });
  say(paint(1, "\nVoice")); if (before.THEA_FOUNDRY_ENDPOINT) say("Already chosen."); else { const found = await chooseVoice(); if (found) await keepVoice(found); else say("Skipped. Later: thea configure azure"); }
  say(paint(1, "\nThinking")); if (process.env.THEA_YES || (await models()).state === "ok") say((await models()).detail); else if (!await login()) say("Skipped. Later: thea configure login");
  say(paint(1, "\nJobs")); await board(port); const rex = await workers(run); say(rex.state === "ok" ? "Board ready, and Rex is running." : `Board ready. ${rex.detail} ${rex.fix}`);
  say(paint(1, "\nStarting")); await writeUnits(home);
  if (!(await run("loginctl", "enable-linger")).ok) say("She will stop when you log out. To keep her on: sudo loginctl enable-linger " + (process.env.USER || ""));
  if (running) await restart(); else await start();
  if (!await healthy(release.version, 60)) throw new Stop("She did not start. Look at: thea logs");
  say(`Thea ${release.version} is running.`); await network();
  say(paint(1, "\nChecks")); await doctor(); say(`\nNext: open the Thea app and sign in to the same Tailscale network.\nChange anything with ${service} configure, and check her with ${service} doctor.`);
}
async function network(wait = true) {
  let told = "";
  for (const end = Date.now() + 10 * 60_000; Date.now() < end; await sleep(1000)) {
    const now = await health(), state = now?.tailscale?.state; if (!state || state === "off" || state === "running" || (!wait && state === "starting")) return;
    if (state !== told && state !== "starting") {
      const status = await api<{ url?: string }>("/api/tailscale").catch(() => ({ url: undefined }));
      // The state can arrive a moment before its link.
      if (state === "signin" && !status.url) continue; told = state;
      say(state === "signin" ? `\nTo reach her from your Mac and iPhone, open this and sign in to Tailscale:\n\n  ${status.url}\n` : state === "https" ? "\nIn the Tailscale admin console, under DNS, turn on MagicDNS and HTTPS Certificates." : "\nApprove this machine in the Tailscale admin console.");
      if (!wait || !process.stdout.isTTY || process.env.THEA_YES) return; say("Waiting. Press Ctrl+C to do it later; she is already running.");
    }
  }
}

/** The last step of the installer: puts this version in place and nothing more. */
function install() { link(release.version); const name = command(); say(`\nThea ${release.version} is downloaded. To set her up and start her:\n\n  ${name} start\n`); }
async function begin() {
  if (!installed()) return firstStart();
  await start(); if (!await healthy(release.version, 60)) throw new Stop("She is not answering. Look at: thea logs"); say(`Thea ${release.version} is running.`); await network(false);
}
const onOff = (value: string) => { if (!["on", "off"].includes(value)) throw new Stop("Say on or off."); return value === "on" ? "true" : "false"; };
/** Things only the server's own settings file holds. The Mac app has the rest. */
const OWN: Record<string, { about: string; key: string; usual: string; valid(value: string): string }> = {
  folder: { about: "The folder she works from", key: "THEA_BRAIN_CWD", usual: homedir(), valid: value => { const path = resolve(value.replace(/^~(?=\/|$)/, homedir())); if (!existsSync(path)) throw new Stop(`${path} does not exist.`); return path; } },
  name: { about: "Her name on your Tailscale network", key: "THEA_TAILSCALE_NAME", usual: "thea", valid: value => { if (!/^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$/.test(value) || value.startsWith("thea-app-")) throw new Stop("Use a short name of small letters, digits and dashes."); return value; } },
  tailscale: { about: "Whether other devices can reach her: on or off", key: "THEA_TAILSCALE", usual: "true", valid: onOff },
  tools: { about: "Whether she uses the MCP servers set up in Pi: on or off", key: "THEA_BRAIN_MCP", usual: "true", valid: onOff },
  port: { about: "Her port on this machine", key: "THEA_PORT", usual: "4310", valid: value => { if (!/^\d{4,5}$/.test(value) || Number(value) > 65535) throw new Stop("Use a number from 1000 to 65535."); return value; } },
};
async function configure([what, value]: string[]) {
  const plain = (key: string) => { const item = OWN[key]!, now = settings().env[item.key] || item.usual; return now === "true" ? "on" : now === "false" ? "off" : now; };
  if (!what) {
    const now = voiceNow(), up = await health(), copy = up && await api<{ enabled: boolean; account: string }>("/api/backup").catch(() => undefined);
    const rows: [string, string, string][] = [["azure", "Her voice", now.endpoint ? `${now.model} at ${new URL(now.endpoint).hostname}` : "not set up"], ["login", "The AI accounts she can think with", (await accounts().catch(() => [])).map(account => account.name).join(", ") || "none"], ["backups", "Nightly encrypted copies in Azure", copy ? copy.enabled ? copy.account : "off" : "start her to see"], ...Object.keys(OWN).map((key): [string, string, string] => [key, OWN[key]!.about, plain(key)])];
    for (const [key, about, state] of rows) say(`  ${paint(36, key.padEnd(11))}${about.padEnd(58)}${state}`); say(`\nChange one with: ${service} configure NAME [VALUE]\nHer models, workers, WhatsApp and looks are in the Mac app.`); return;
  }
  if (what === "azure") { await signedIn(); const found = await chooseVoice(true); if (found) await keepVoice(found); else say("Nothing changed."); if (packaged && await health() && !(await api<{ ready: boolean }>("/api/backup")).ready && await yes("Set up nightly encrypted backups in Azure too?")) await setUpBackups(); return; }
  if (what === "login") {
    if (!await login(value)) throw new Stop("Not signed in."); if (packaged && await health()) { await restart(); await healthy(release.version, 60); }
    say(`${(await models()).detail}. Choose her model in the Mac app, under Server.`); return;
  }
  if (what === "backups") { await signedIn(); await setUpBackups(); return; }
  const item = OWN[what]; if (!item) throw new Stop(`There is nothing called ${what}. See: ${service} configure`);
  if (value === undefined) { say(`${plain(what)}\n\n${item.about}. Change it with: ${service} configure ${what} VALUE`); return; }
  const next = item.valid(value), up = await health(); if (what === "port" && next !== settings().env.THEA_PORT && !await free(Number(next))) throw new Stop(`Something else is using port ${next}.`);
  writeEnv(envFile, { [item.key]: next }); if (packaged && up) { await restart(); if (!await healthy(release.version, 60)) throw new Stop("Saved, but she is not answering. Look at: thea logs"); } say(`${item.about.split(":")[0]}: ${plain(what)}`);
}
/** Puts a backup in place. What was here before is kept beside it. */
async function restore([keyFile, name, account]: string[]) {
  if (!packaged) throw new Stop("Only for an installed Thea."); if (!keyFile) throw new Stop(`Usage: ${service} backup restore KEY_FILE [NAME] [STORAGE_ACCOUNT]\nKEY_FILE is a file with your recovery key in it. NAME is one from the list, or a file. Without it, the latest is used.`);
  if (!name || !existsSync(name)) await signedIn(); const { fetchBackup } = await import("./restore.js"), work = mkdtempSync(join(tmpdir(), "thea-restore-"));
  try {
    const saved = await backupAccount(), found = await fetchBackup(account || saved, resolve(keyFile), name, join(work, "out")), from = join(work, "out/thea");
    say(`This backup was made ${new Date(found.made).toLocaleString()} and has ${found.turns} lines of conversation.`);
    if (!process.argv.includes("--yes") && !await yes("Replace what she knows now with it?")) throw new Stop("Nothing was changed.");
    const running = installed() && !!await health(); if (installed()) await stop();
    const data = join(home, ".local"), aside = join(home, `before-restore-${Date.now()}`), port = settings().env.THEA_PORT; mkdirSync(data, { recursive: true, mode: 0o700 }); mkdirSync(aside, { mode: 0o700 });
    for (const part of ["thea.db", "thea.db-wal", "thea.db-shm", "brain", "vikunja"]) if (existsSync(join(data, part))) renameSync(join(data, part), join(aside, part)); if (existsSync(envFile)) renameSync(envFile, join(aside, ".env"));
    for (const part of ["thea.db", "brain", "vikunja"]) if (existsSync(join(from, part))) cpSync(join(from, part), join(data, part), { recursive: true }); if (existsSync(join(from, "env"))) { cpSync(join(from, "env"), envFile); chmodSync(envFile, 0o600); }
    // Folders and ports belong to this machine, not the one the backup came from.
    const folder = readEnv(envFile).THEA_BRAIN_CWD; writeEnv(envFile, { THEA_PORT: port, THEA_BRAIN_CWD: folder && existsSync(folder) ? undefined : homedir() }); const { moveBoard } = await import("@thea/vikunja"); await moveBoard(join(data, "vikunja"));
    say(`Restored. What was here before is in ${aside}.`); if (running) await begin(); else say(`Start her with: ${service} start`); say("WhatsApp and Tailscale sign-ins are not in backups, so sign in to those again.");
  } finally { rmSync(work, { recursive: true, force: true }); }
}
async function backupAccount() {
  const file = resolve(home, settings().env.THEA_DB_PATH || ".local/thea.db"); if (!existsSync(file)) return settings().env.THEA_BACKUP_ACCOUNT || "";
  const db = new DatabaseSync(file, { readOnly: true }); try { return String(JSON.parse(String(db.prepare("SELECT value FROM settings WHERE key='backup-config'").get()?.value || "{}")).account || settings().env.THEA_BACKUP_ACCOUNT || ""); } catch { return ""; } finally { db.close(); }
}

const downloads = () => (process.env.THEA_RELEASES || release.downloads || "").replace(/\/$/, "");
async function find(version?: string) {
  if (!downloads()) throw new Stop("This copy does not know where updates come from. Set THEA_RELEASES.");
  const release = await latest(downloads(), version), file = pick(release.sums); if (!file) throw new Stop(`There is no download for this kind of machine (linux ${process.arch}).`); return { ...file, from: release.from };
}
async function update(args: string[]) {
  if (!packaged) throw new Stop("This is a source checkout. Update it with Git; see site/docs/self-updates.md.");
  const wanted = args.find(arg => !arg.startsWith("--")), found = await find(wanted);
  if (found.version === release.version) { say(`Thea ${release.version} is ${wanted ? "already installed" : "the latest version"}.${installed() ? "" : ` Set her up with: ${service} start`}`); return; }
  if (!newer(found.version, release.version)) throw new Stop(`${found.version} is older than ${release.version}. Going back could lose data, so it is not supported.`);
  if (args.includes("--check")) { say(`Thea ${found.version} is available. You have ${release.version}.`); return; }
  // Asked from inside her own service, stopping it would also stop this.
  if (inside()) { const sent = await run("systemd-run", "--user", "--collect", "--unit", `${service}-update-${Date.now()}`, "--setenv", "PATH=" + process.env.PATH, "--setenv", "THEA_SERVICE=" + service, ...["THEA_RELEASES", "THEA_UPDATE_KEY"].flatMap(name => process.env[name] ? ["--setenv", `${name}=${process.env[name]}`] : []), join(home, "current/bin/thea"), "update", found.version); if (!sent.ok) throw new Stop("The update could not be started."); say(`Updating to ${found.version} once nobody is talking to her.`); return; }
  const target = join(home, "versions", found.version), work = join(home, "versions", ".new"); rmSync(work, { recursive: true, force: true }); mkdirSync(work, { recursive: true, mode: 0o700 });
  note(home, { version: found.version, state: "preparing" });
  try {
    say(`Downloading Thea ${found.version}…`); const response = await fetch(`${found.from}/${found.file}`); if (!response.ok || !response.body) throw new Stop("The download failed.");
    const file = join(work, "thea.tar.gz"), hash = createHash("sha256");
    await pipeline(Readable.fromWeb(response.body as never), async function* (source) { for await (const chunk of source) { hash.update(chunk as Buffer); yield chunk; } }, createWriteStream(file));
    if (hash.digest("hex") !== found.sha256) throw new Stop("The download is damaged, so it was not installed.");
    mkdirSync(join(work, "app")); if (!(await run("tar", "-xzf", file, "-C", join(work, "app"), "--strip-components=1")).ok) throw new Stop("The download could not be unpacked.");
    rmSync(target, { recursive: true, force: true }); renameSync(join(work, "app"), target);
  } catch (error) { note(home, { version: found.version, state: "failed", message: error instanceof Stop ? error.message : "The download failed." }); throw error; } finally { rmSync(work, { recursive: true, force: true }); }
  // The new version switches itself in, so it can bring its own steps.
  process.exitCode = spawnSync(join(target, "bin/thea"), ["activate", ...(args.includes("--now") ? ["--now"] : [])], { stdio: "inherit" }).status ?? 1;
}
/** Runs as the new version. The old one comes back, with its database, if this one does not start. */
async function activate(args: string[]) {
  if (!installed()) return install();
  const before = basename(realpathSync(join(home, "current"))), database = resolve(home, settings().env.THEA_DB_PATH || ".local/thea.db"), saved = join(home, ".local/before-update", `${before}.db`);
  if (!args.includes("--now")) for (let told = false; ; await sleep(3000)) { const now = await health(); if (!now || (now.voice === "off" && mind(now) !== "working")) break; note(home, { version: release.version, state: "waiting" }); if (!told) { say("Waiting until nobody is talking to her…"); told = true; } }
  process.env.THEA_KEEP_PATH = "1"; say(`Switching from ${before} to ${release.version}…`); note(home, { version: release.version, state: "switching" }); await stop();
  try {
    mkdirSync(dirname(saved), { recursive: true, mode: 0o700 }); rmSync(saved, { force: true });
    if (existsSync(database)) { const db = new DatabaseSync(database); try { await backup(db, saved); } finally { db.close(); } chmodSync(saved, 0o600); }
    link(release.version); await writeUnits(home); await start(); if (!await healthy(release.version, 60)) throw new Error();
  } catch {
    say("The new version did not start. Putting the old one back…"); await systemctl("stop", service + ".service", service + "-board.service");
    if (existsSync(saved)) { for (const end of ["-wal", "-shm"]) rmSync(database + end, { force: true }); rmSync(database, { force: true }); const db = new DatabaseSync(saved); try { await backup(db, database); } finally { db.close(); } chmodSync(database, 0o600); }
    link(before); await start(); const back = await healthy(before, 60), message = back ? `Still running ${before}. Nothing was lost.` : "The old version did not start either. Look at: thea logs";
    note(home, { version: release.version, state: "failed", message: back ? `${release.version} did not start, so ${before} was put back. Nothing was lost.` : message }); throw new Stop(message);
  }
  for (const name of readdirSync(join(home, "versions"))) if (![before, release.version].includes(name)) rmSync(join(home, "versions", name), { recursive: true, force: true });
  for (const name of readdirSync(dirname(saved))) if (name !== basename(saved)) rmSync(join(dirname(saved), name), { force: true });
  note(home, { version: release.version, state: "done" }); say(`Thea ${release.version} is running.`);
}
async function uninstall(args: string[]) {
  if (!packaged) throw new Stop("This is a source checkout, so there is nothing to uninstall.");
  const purge = args.includes("--purge"); if (purge && !args.includes("--yes") && await ask(`This deletes her memories, conversations, jobs and logins in ${home}. Type delete to go on: `) !== "delete") throw new Stop("Nothing was removed.");
  await removeUnits(); const file = join(homedir(), ".local/bin", service); try { if (realpathSync(file).startsWith(realpathSync(home) + "/")) rmSync(file, { force: true }); } catch { /* Already gone. */ }
  if (purge) rmSync(home, { recursive: true, force: true }); else { rmSync(join(home, "current"), { force: true }); rmSync(join(home, "versions"), { recursive: true, force: true }); }
  say(purge ? "Thea and everything she knew are gone from this machine." : `Thea is removed. Her memories and settings are still in ${home}; installing her again uses them.`); say("Remove her machine in the Tailscale admin console too. Anything in Azure is still there.");
}
async function status() {
  if (packaged && !installed()) { say(`Thea ${release.version} is downloaded but not set up. To do that: ${service} start`); return; }
  const now = await health(); say(`Thea ${release.version}${packaged ? "" : " (source checkout)"}: ${now ? now.version === release.version ? "running" : `running ${now.version || "an older version"}` : "not running"}`);
  if (now?.tailscale?.address) say("https://" + now.tailscale.address); else if (now) await network(false);
  if (packaged && downloads()) { const next = await find().catch(() => undefined); if (next && newer(next.version, release.version)) say(`Version ${next.version} is available: thea update`); }
}
const HELP = `Thea ${release.version}

  thea start              sets her up the first time, then starts her
  thea stop, restart
  thea status             is she running, and where
  thea doctor             checks everything, and says how to fix it
  thea configure          her Azure resources, sign-ins, backups and more
  thea update [version]   a newer version; --check only looks, --now does not wait for a quiet moment
  thea backup             now, list, or restore KEY_FILE
  thea logs               follow what she is doing
  thea uninstall          keeps what she knows; --purge deletes it
  thea version`;
const [action = "help", ...args] = process.argv.slice(2);
try {
  if (["start", "stop", "restart", "install"].includes(action) && !packaged) throw new Stop("This is her source code, not an installed Thea. See Developing in the docs.");
  if (action === "start") await begin();
  else if (action === "stop") { await stop(); say("Stopped. She will start again with the machine, or with: thea start"); }
  else if (action === "restart") { if (!installed()) await firstStart(); else { await restart(); say(await healthy(release.version, 60) ? "Running." : "Not answering yet. Look at: thea logs"); } }
  else if (action === "install") install();
  else if (action === "doctor") process.exitCode = await doctor() ? 0 : 1;
  else if (action === "status") await status();
  else if (action === "configure") await configure(args);
  else if (action === "logs") process.exitCode = spawnSync("journalctl", ["--user", "-u", service, "-u", service + "-board", "-n", "100", ...(args.includes("--once") ? ["--no-pager"] : ["-f"])], { stdio: "inherit" }).status ?? 1;
  else if (action === "update") await update(args);
  else if (action === "activate") await activate(args);
  else if (action === "backup" && args[0] === "restore") await restore(args.slice(1).filter(arg => !arg.startsWith("--")));
  else if (action === "backup" && args[0] === "now") { say("Backing up…"); await api("/api/backup/now", {}); say("Done."); }
  else if (action === "backup" && args[0] === "list") { const { listBackups } = await import("./restore.js"); say((await listBackups(args[1] || await backupAccount())).join("\n") || "No backups yet."); }
  else if (action === "backup") { say("Use: thea backup now, list, or restore KEY_FILE. To turn backups on: thea configure backups"); process.exitCode = 2; }
  else if (action === "uninstall") await uninstall(args);
  else if (action === "version" || action === "--version") say(release.version + (release.commit ? ` (${release.commit.slice(0, 7)})` : ""));
  else { say(HELP); if (!["help", "--help", "-h"].includes(action)) process.exitCode = 2; }
} catch (error) { process.stderr.write((error instanceof Error ? error.message : "Something went wrong.") + "\n"); process.exitCode = 1; }
