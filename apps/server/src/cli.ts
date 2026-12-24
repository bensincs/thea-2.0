// The `thea` command: sets up, checks, updates and removes a Thea server.
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { chmodSync, closeSync, createReadStream, createWriteStream, existsSync, mkdirSync, openSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, symlinkSync } from "node:fs";
import { createServer } from "node:net";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline/promises";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { setTimeout as sleep } from "node:timers/promises";
import { backup, DatabaseSync } from "node:sqlite";
import { config, repo } from "./config.js";
import { azure, checks, models, pi, run, workers, type Check, type Health } from "./checks.js";
import { readEnv, writeEnv } from "./env.js";
import { createVoice, findVoice, type VoiceModel } from "./foundry.js";
import { foreign, inside, removeUnits, restart, service, start, stop, systemctl, writeUnits } from "./service.js";
import { newer, pick, release, VERSION } from "./version.js";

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

async function chooseVoice(make = false): Promise<VoiceModel | undefined> {
  say("Looking for a live voice model in your Azure subscription…"); const found = await findVoice(run);
  if (found.length === 1 && !make) { say(`Using ${found[0]!.deployment} in ${found[0]!.account}.`); return found[0]; }
  if (found.length) {
    found.forEach((item, i) => say(`  ${i + 1}. ${item.deployment} in ${item.account}`));
    const picked = found[Number(await ask(`Which one? 1 to ${found.length}, or Enter for none: `)) - 1]; if (picked) return picked;
  } else say("There is none yet.");
  const answer = await ask("Create one now? You pay Azure only for the calls you make. [y/N] "); if (!/^y(es)?$/i.test(answer || "")) return undefined;
  return createVoice(run, root, (await ask("Azure region [swedencentral]: ")) || "swedencentral");
}
const keepVoice = (found: VoiceModel) => writeEnv(envFile, { THEA_FOUNDRY_ENDPOINT: found.endpoint, THEA_LIVE_DEPLOYMENT: found.deployment });
function login() { return spawnSync(pi(), ["auth", "login", "github-copilot", "--no-browser"], { stdio: "inherit" }).status === 0; }
async function chooseModels() {
  const { env } = settings(); if (env.THEA_BRAIN_MODEL) return;
  const { availableModels } = await import("@thea/brain"), known = await availableModels().catch(() => [] as string[]), pickOne = (wanted: string[]) => wanted.find(name => known.includes(name));
  const brain = pickOne(["gpt-6-luna"]), worker = pickOne(["gpt-6.1-sol", "gpt-6-luna"]);
  writeEnv(envFile, { ...(brain ? { THEA_BRAIN_MODEL: brain, THEA_BRAIN_THINKING: "low" } : {}), ...(worker ? { THEA_WORKER_MODEL: worker, THEA_WORKER_THINKING: "high" } : {}) });
  if (!brain) say("Choose her brain's model in the Mac app, under Server.");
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
  if (old && !old.startsWith(realpathSync(home) + "/")) { say(`${file} is something else, so use ${target} instead.`); return; }
  rmSync(file, { force: true }); symlinkSync(target, file); if (!(process.env.PATH || "").split(":").includes(bin)) say(`Add ${bin} to your PATH to use the ${service} command.`);
}
const mind = (now: Health) => typeof now.brain === "object" ? now.brain.state : undefined;
async function healthy(version: string, seconds: number) {
  for (const end = Date.now() + seconds * 1000; Date.now() < end; await sleep(500)) { const now = await health(); if (now?.version === version && mind(now) !== "starting") return now; }
  return undefined;
}

async function setup() {
  if (!packaged) throw new Stop("This is a source checkout. See site/docs/server.md, or use the installer.");
  if (process.getuid?.() === 0) throw new Stop("Run this as yourself, not as root: she works with your account's files and logins.");
  const other = foreign(); if (other) throw new Stop(`${other} belongs to something else. Remove it, or set THEA_SERVICE to another name.`);
  const account = await azure(run); if (account.state !== "ok") throw new Stop(`${account.detail} ${account.fix}`);
  mkdirSync(join(home, ".local"), { recursive: true, mode: 0o700 }); chmodSync(home, 0o700);
  const running = await health(), before = readEnv(envFile), port = before.THEA_PORT ? Number(before.THEA_PORT) : await freePort(Number(process.env.THEA_PORT || 4310));
  if (before.THEA_PORT && !running && !await free(port)) throw new Stop(`Something else is using port ${port}. Stop it, or change THEA_PORT in ${envFile}.`);
  writeEnv(envFile, { THEA_PORT: before.THEA_PORT ? undefined : String(port), THEA_AZURE_CREDENTIAL: before.THEA_AZURE_CREDENTIAL ? undefined : "azure-cli", THEA_BRAIN_CWD: before.THEA_BRAIN_CWD ? undefined : homedir(), THEA_TAILSCALE: before.THEA_TAILSCALE ? undefined : process.env.THEA_TAILSCALE, THEA_TAILSCALE_NAME: before.THEA_TAILSCALE_NAME ? undefined : process.env.THEA_TAILSCALE_NAME });
  say(paint(1, "\nVoice")); if (before.THEA_FOUNDRY_ENDPOINT) say("Already chosen."); else { const found = await chooseVoice(); if (found) keepVoice(found); else say("Skipped. Later: thea azure"); }
  say(paint(1, "\nThinking")); if ((await models(run)).state === "ok") say("Already signed in to GitHub Copilot."); else if (await ask("Sign in to GitHub Copilot now? Press Enter, or n to skip: ").then(answer => answer !== undefined && !/^n/i.test(answer))) login(); else say("Skipped. Later: thea login");
  if ((await models(run)).state === "ok") await chooseModels();
  say(paint(1, "\nJobs")); await board(port); const rex = await workers(run); say(rex.state === "ok" ? "Board ready, and Rex is running." : `Board ready. ${rex.detail} ${rex.fix}`);
  say(paint(1, "\nStarting")); link(release.version); command(); await writeUnits(home);
  if (!(await run("loginctl", "enable-linger")).ok) say("She will stop when you log out. To keep her on: sudo loginctl enable-linger " + (process.env.USER || ""));
  if (running) await restart(); else await start();
  if (!await healthy(release.version, 60)) throw new Stop("She did not start. Look at: thea logs");
  say(`Thea ${release.version} is running.`); await network();
  say(paint(1, "\nChecks")); await doctor(); say(`\nNext: open the Thea app and sign in to the same Tailscale network. Check her any time with: ${service} doctor`);
}
async function network(wait = true) {
  let told = "";
  for (const end = Date.now() + 10 * 60_000; Date.now() < end; await sleep(1000)) {
    const now = await health(), state = now?.tailscale?.state; if (!state || state === "off" || state === "running" || (!wait && state === "starting")) return;
    if (state !== told && state !== "starting") {
      const at = `http://127.0.0.1:${settings().port}`, hello = await fetch(at + "/api/bootstrap"), { csrf } = await hello.json() as { csrf: string };
      const status = await (await fetch(at + "/api/tailscale", { headers: { "X-Thea-Csrf": csrf, Cookie: hello.headers.get("set-cookie")!.split(";")[0]! } })).json().catch(() => ({})) as { url?: string };
      // The state can arrive a moment before its link.
      if (state === "signin" && !status.url) continue; told = state;
      say(state === "signin" ? `\nTo reach her from your Mac and iPhone, open this and sign in to Tailscale:\n\n  ${status.url}\n` : state === "https" ? "\nIn the Tailscale admin console, under DNS, turn on MagicDNS and HTTPS Certificates." : "\nApprove this machine in the Tailscale admin console.");
      if (!wait || !process.stdout.isTTY || process.env.THEA_YES) return; say("Waiting. Press Ctrl+C to do it later; she is already running.");
    }
  }
}

const downloads = () => (process.env.THEA_RELEASES || release.downloads || "").replace(/\/$/, "");
async function latest(version?: string) {
  if (!downloads()) throw new Stop("This copy does not know where updates come from. Set THEA_RELEASES.");
  if (version && !VERSION.test(version)) throw new Stop("Give a version like 1.2.3.");
  const from = version ? `${downloads()}/download/v${version}` : `${downloads()}/latest/download`, response = await fetch(from + "/SHA256SUMS", { signal: AbortSignal.timeout(15_000) }).catch(() => undefined);
  if (!response?.ok) throw new Stop(version ? `Version ${version} was not found.` : "Updates could not be checked.");
  const found = pick(await response.text()); if (!found) throw new Stop(`There is no download for this kind of machine (linux ${process.arch}).`); return { ...found, from };
}
async function update(args: string[]) {
  if (!packaged) throw new Stop("This is a source checkout. Update it with Git; see site/docs/self-updates.md.");
  const wanted = args.find(arg => !arg.startsWith("--")), found = await latest(wanted);
  if (found.version === release.version) { say(`Thea ${release.version} is ${wanted ? "already installed" : "the latest version"}.`); return; }
  if (!newer(found.version, release.version)) throw new Stop(`${found.version} is older than ${release.version}. Going back could lose data, so it is not supported.`);
  if (args.includes("--check")) { say(`Thea ${found.version} is available. You have ${release.version}.`); return; }
  // Asked from inside her own service, stopping it would also stop this.
  if (inside()) { const sent = await run("systemd-run", "--user", "--collect", "--unit", `${service}-update-${Date.now()}`, "--setenv", "PATH=" + process.env.PATH, "--setenv", "THEA_SERVICE=" + service, ...(process.env.THEA_RELEASES ? ["--setenv", "THEA_RELEASES=" + process.env.THEA_RELEASES] : []), join(home, "current/bin/thea"), "update", found.version); if (!sent.ok) throw new Stop("The update could not be started."); say(`Updating to ${found.version} once nobody is talking to her.`); return; }
  const target = join(home, "versions", found.version), work = join(home, "versions", ".new"); rmSync(work, { recursive: true, force: true }); mkdirSync(work, { recursive: true, mode: 0o700 });
  try {
    say(`Downloading Thea ${found.version}…`); const response = await fetch(`${found.from}/${found.file}`); if (!response.ok || !response.body) throw new Stop("The download failed.");
    const file = join(work, "thea.tar.gz"), hash = createHash("sha256");
    await pipeline(Readable.fromWeb(response.body as never), async function* (source) { for await (const chunk of source) { hash.update(chunk as Buffer); yield chunk; } }, createWriteStream(file));
    if (hash.digest("hex") !== found.sha256) throw new Stop("The download is damaged, so it was not installed.");
    mkdirSync(join(work, "app")); if (!(await run("tar", "-xzf", file, "-C", join(work, "app"), "--strip-components=1")).ok) throw new Stop("The download could not be unpacked.");
    rmSync(target, { recursive: true, force: true }); renameSync(join(work, "app"), target);
  } finally { rmSync(work, { recursive: true, force: true }); }
  // The new version switches itself in, so it can bring its own steps.
  process.exitCode = spawnSync(join(target, "bin/thea"), ["activate", ...(args.includes("--now") ? ["--now"] : [])], { stdio: "inherit" }).status ?? 1;
}
/** Runs as the new version. The old one comes back, with its database, if this one does not start. */
async function activate(args: string[]) {
  const before = basename(realpathSync(join(home, "current"))), database = resolve(home, settings().env.THEA_DB_PATH || ".local/thea.db"), saved = join(home, ".local/before-update", `${before}.db`);
  if (!args.includes("--now")) for (let told = false; ; await sleep(3000)) { const now = await health(); if (!now || (now.voice === "off" && mind(now) !== "working")) break; if (!told) { say("Waiting until nobody is talking to her…"); told = true; } }
  process.env.THEA_KEEP_PATH = "1"; say(`Switching from ${before} to ${release.version}…`); await stop();
  try {
    mkdirSync(dirname(saved), { recursive: true, mode: 0o700 }); rmSync(saved, { force: true });
    if (existsSync(database)) { const db = new DatabaseSync(database); try { await backup(db, saved); } finally { db.close(); } chmodSync(saved, 0o600); }
    link(release.version); await writeUnits(home); await start(); if (!await healthy(release.version, 60)) throw new Error();
  } catch {
    say("The new version did not start. Putting the old one back…"); await systemctl("stop", service + ".service", service + "-board.service");
    if (existsSync(saved)) { for (const end of ["-wal", "-shm"]) rmSync(database + end, { force: true }); rmSync(database, { force: true }); const db = new DatabaseSync(saved); try { await backup(db, database); } finally { db.close(); } chmodSync(database, 0o600); }
    link(before); await start(); throw new Stop(await healthy(before, 60) ? `Still running ${before}. Nothing was lost.` : "The old version did not start either. Look at: thea logs");
  }
  for (const name of readdirSync(join(home, "versions"))) if (![before, release.version].includes(name)) rmSync(join(home, "versions", name), { recursive: true, force: true });
  for (const name of readdirSync(dirname(saved))) if (name !== basename(saved)) rmSync(join(dirname(saved), name), { force: true });
  say(`Thea ${release.version} is running.`);
}
async function uninstall(args: string[]) {
  if (!packaged) throw new Stop("This is a source checkout, so there is nothing to uninstall.");
  const purge = args.includes("--purge"); if (purge && !args.includes("--yes") && await ask(`This deletes her memories, conversations, jobs and logins in ${home}. Type delete to go on: `) !== "delete") throw new Stop("Nothing was removed.");
  await removeUnits(); const file = join(homedir(), ".local/bin", service); try { if (realpathSync(file).startsWith(realpathSync(home) + "/")) rmSync(file, { force: true }); } catch { /* Already gone. */ }
  if (purge) rmSync(home, { recursive: true, force: true }); else { rmSync(join(home, "current"), { force: true }); rmSync(join(home, "versions"), { recursive: true, force: true }); }
  say(purge ? "Thea and everything she knew are gone from this machine." : `Thea is removed. Her memories and settings are still in ${home}; installing again uses them.`); say("Remove her machine in the Tailscale admin console too. Anything in Azure is still there.");
}
async function status() {
  const now = await health(); say(`Thea ${release.version}${packaged ? "" : " (source checkout)"}: ${now ? now.version === release.version ? "running" : `running ${now.version || "an older version"}` : "not running"}`);
  if (now?.tailscale?.address) say("https://" + now.tailscale.address); else if (now) await network(false);
  if (packaged && downloads()) { const next = await latest().catch(() => undefined); if (next && newer(next.version, release.version)) say(`Version ${next.version} is available: thea update`); }
}
const HELP = `Thea ${release.version}

  thea doctor             check everything, with how to fix it
  thea status             is she running, and where
  thea start|stop|restart
  thea logs               follow what she is doing
  thea update [version]   get a newer version; --check only looks, --now does not wait for a quiet moment
  thea login              sign in to GitHub Copilot
  thea azure              choose or create her voice model
  thea backup list|restore
  thea uninstall          keeps what she knows; --purge deletes it
  thea version`;
const [action = "help", ...args] = process.argv.slice(2);
try {
  if (action === "setup") await setup();
  else if (action === "doctor") process.exitCode = await doctor() ? 0 : 1;
  else if (action === "status") await status();
  else if (action === "start" || action === "stop" || action === "restart") { if (!packaged) throw new Stop("Only for an installed Thea. See site/docs/server.md."); await { start, stop, restart }[action](); if (action !== "stop") say(await healthy(release.version, 60) ? "Running." : "Not answering yet. Look at: thea logs"); }
  else if (action === "logs") process.exitCode = spawnSync("journalctl", ["--user", "-u", service, "-u", service + "-board", "-n", "100", ...(args.includes("--once") ? ["--no-pager"] : ["-f"])], { stdio: "inherit" }).status ?? 1;
  else if (action === "update") await update(args);
  else if (action === "activate") await activate(args);
  else if (action === "login") { if (!login()) throw new Stop("Not signed in."); await chooseModels(); if (packaged && await health()) { await restart(); say("Signed in, and restarted her."); } }
  else if (action === "azure") { const account = await azure(run); if (account.state !== "ok") throw new Stop(`${account.detail} ${account.fix}`); const found = await chooseVoice(true); if (found) { keepVoice(found); if (packaged && await health()) await restart(); say(`Using ${found.deployment} in ${found.account}. If the Mac app has its own Voice settings saved, change them there.`); } }
  else if (action === "backup") { const { backupCommand } = await import("./restore.js"); await backupCommand(home, args); }
  else if (action === "uninstall") await uninstall(args);
  else if (action === "version" || action === "--version") say(release.version + (release.commit ? ` (${release.commit.slice(0, 7)})` : ""));
  else { say(HELP); if (!["help", "--help", "-h"].includes(action)) process.exitCode = 2; }
} catch (error) { process.stderr.write((error instanceof Error ? error.message : "Something went wrong.") + "\n"); process.exitCode = 1; }
