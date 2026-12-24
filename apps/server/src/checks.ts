import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { statfs } from "node:fs/promises";
import { checkFoundry } from "@thea/voice";
import { accounts, type Account } from "@thea/brain";

/** "fail" stops Thea. "off" means she runs without that part. */
export interface Check { id: string; name: string; state: "ok" | "off" | "fail"; detail: string; fix?: string }
export type Run = (command: string, ...args: string[]) => Promise<{ ok: boolean; missing: boolean; out: string }>;
export const run: Run = (command, ...args) => new Promise(done => {
  execFile(command, args, { timeout: 30_000, maxBuffer: 8 * 1024 * 1024 }, (error, out) => done({ ok: !error, missing: (error as NodeJS.ErrnoException | null)?.code === "ENOENT", out: String(out).trim() }));
});
/** Pi as it was installed with Thea, or the owner's own. */
export const pi = () => process.env.THEA_PI || "pi";

export async function azure(run: Run): Promise<Check> {
  const base = { id: "azure", name: "Azure sign-in" };
  const account = await run("az", "account", "show", "--output", "json");
  if (account.missing) return { ...base, state: "off", detail: "The Azure CLI is not installed.", fix: "Install it from https://aka.ms/install-azure-cli, then run: az login" };
  // An account can be listed long after its login has expired, so ask for a token too.
  if (!account.ok || !(await run("az", "account", "get-access-token", "--output", "none")).ok) return { ...base, state: "off", detail: "The Azure CLI is not signed in.", fix: "Run: az login" };
  let name = ""; try { name = String(JSON.parse(account.out).name); } catch { /* The name is only for show. */ }
  return { ...base, state: "ok", detail: name ? `Signed in, using ${name}` : "Signed in" };
}
/** Any account will do: she uses whatever Pi is signed in to. */
export async function models(ask = accounts): Promise<Check> {
  const base = { id: "models", name: "Thinking" }, found = await ask().catch(() => []);
  return found.length ? { ...base, state: "ok", detail: `Signed in to ${found.map(account => account.name).join(", ")}` } : { ...base, state: "off", detail: "Not signed in to any AI model, so she cannot think or act.", fix: "Run: thea configure login" };
}
export async function workers(run: Run): Promise<Check> {
  const base = { id: "workers", name: "Background workers" }, rex = await run("rex", "--autostart=false", "ls", "--json");
  if (rex.missing) return { ...base, state: "off", detail: "Rex is not installed, so jobs wait on the board.", fix: "Install Rex: https://superlogical.com" };
  return rex.ok ? { ...base, state: "ok", detail: "Rex is running" } : { ...base, state: "off", detail: "Rex is installed but not running, so jobs wait on the board.", fix: "Start Rex, then run: thea doctor" };
}
export async function voice(now: { endpoint: string; model: string; signIn: string }, ask = checkFoundry): Promise<Check> {
  const base = { id: "voice", name: "Voice" };
  if (!now.endpoint || !now.model) return { ...base, state: "off", detail: "No voice model is chosen.", fix: "Run: thea configure azure" };
  try { await ask(now.endpoint, now.model, now.signIn); return { ...base, state: "ok", detail: `${now.model} at ${new URL(now.endpoint).hostname}` }; }
  catch (error) { return { ...base, state: "off", detail: error instanceof Error ? error.message : "Voice did not answer.", fix: "Check the Voice settings in the Mac app, or run: thea configure azure" }; }
}
export async function git(run: Run): Promise<Check> {
  const base = { id: "git", name: "Git" };
  return (await run("git", "--version")).ok ? { ...base, state: "ok", detail: "Installed" } : { ...base, state: "off", detail: "Not installed, so she cannot work on code.", fix: "Install Git" };
}
export async function disk(home: string): Promise<Check> {
  const found = await statfs(home), free = found.bavail * found.bsize / 1e9;
  return { id: "disk", name: "Disk space", state: free < 0.2 ? "fail" : free < 2 ? "off" : "ok", detail: `${free.toFixed(1)} GB free`, ...(free < 2 ? { fix: "Free some space: updates and backups need about 2 GB" } : {}) };
}
export interface Health { ok: boolean; version?: string; voice?: string; brain?: { state?: string; message?: string } | string; board?: { configured?: boolean; error?: string }; tailscale?: { state?: string; address?: string } }
/** What only the running server knows. */
export function live(health: Health | undefined, start = "thea start"): Check[] {
  if (!health) return [{ id: "server", name: "Server", state: "fail", detail: "Not running.", fix: `Run: ${start}` }];
  const net = health.tailscale, mind = typeof health.brain === "object" ? health.brain : undefined, brain = mind?.state;
  return [
    { id: "server", name: "Server", state: "ok", detail: `Running${health.version ? " version " + health.version : ""}` },
    brain === "error" ? { id: "brain", name: "Brain", state: "off", detail: mind?.message || "It could not start.", fix: "Fix the sign-in or model above, then run: thea restart" }
      : brain === "setup" ? { id: "brain", name: "Brain", state: "off", detail: "No model is chosen.", fix: "Choose one in the Mac app, under Server" } : { id: "brain", name: "Brain", state: "ok", detail: "Ready" },
    health.board?.configured && !health.board.error ? { id: "board", name: "Job board", state: "ok", detail: "Connected" } : { id: "board", name: "Job board", state: "off", detail: health.board?.error || "Not answering.", fix: "Run: thea restart, then thea logs" },
    net?.state === "running" ? { id: "network", name: "Tailscale", state: "ok", detail: "https://" + net.address }
      : { id: "network", name: "Tailscale", state: "off", ...({
        signin: { detail: "Waiting for you to sign in.", fix: "Run: thea status" }, approval: { detail: "This machine is waiting for approval.", fix: "Approve it in the Tailscale admin console" },
        https: { detail: "HTTPS certificates or MagicDNS are off.", fix: "Turn both on in the Tailscale admin console, under DNS" }, starting: { detail: "Still connecting.", fix: "Wait a moment, then run: thea doctor" },
      }[net?.state || ""] || { detail: "Off, so only this machine can reach her.", fix: "Run: thea configure tailscale on" }) },
  ];
}
export async function checks(options: { home: string; voice: { endpoint: string; model: string; signIn: string }; health?: Health; run?: Run; accounts?: () => Promise<Account[]>; start?: string }): Promise<Check[]> {
  const go = options.run || run, cli = options.voice.signIn === "azure-cli" || !options.voice.signIn;
  const [space, account, thinking, rex, code] = await Promise.all([disk(existsSync(options.home) ? options.home : "/"), cli ? azure(go) : undefined, models(options.accounts), workers(go), git(go)]);
  // Without a sign-in the voice check could only repeat the same problem.
  const talk = account && account.state !== "ok" ? undefined : await voice(options.voice);
  return [space, account, talk, thinking, rex, code, ...live(options.health, options.start)].filter((check): check is Check => !!check);
}
