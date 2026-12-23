import { execFile } from "node:child_process";
import { cp, mkdir, mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { backup, DatabaseSync } from "node:sqlite";
import { tmpdir } from "node:os";
import { promisify } from "node:util";
import { Decrypter, Encrypter, generateX25519Identity, identityToRecipient } from "age-encryption";
import type { Store } from "@thea/db";
const exec = promisify(execFile);

export interface Source { home: string; dbPath: string }
async function copyDatabase(from: string, to: string) { const db = new DatabaseSync(from, { readOnly: true }); try { await backup(db, to); } finally { db.close(); } }
const missing = (error: unknown) => { if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error; };
/** Everything needed to bring this Thea back. Her WhatsApp and Tailscale logins are left out: they are easy to renew and risky to copy. */
export async function pack({ home, dbPath }: Source): Promise<Buffer> {
  await mkdir(join(home, ".local"), { recursive: true, mode: 0o700 }); const dir = await mkdtemp(join(home, ".local/backup-"));
  try {
    const out = join(dir, "thea"); await mkdir(out, { mode: 0o700 });
    await copyDatabase(dbPath, join(out, "thea.db")); await cp(join(home, ".env"), join(out, "env")).catch(missing); await cp(join(home, ".local/brain"), join(out, "brain"), { recursive: true }).catch(missing);
    const board = join(home, ".local/vikunja"); await cp(board, join(out, "vikunja"), { recursive: true, filter: path => !/\.db(-shm|-wal)?$/.test(path) }).catch(missing);
    for (const name of await readdir(board).catch(() => [])) if (name.endsWith(".db")) await copyDatabase(join(board, name), join(out, "vikunja", name));
    await writeFile(join(out, "about.json"), JSON.stringify({ made: new Date().toISOString(), format: 1 }));
    await exec("tar", ["-czf", join(dir, "thea.tgz"), "-C", dir, "thea"], { maxBuffer: 1024 * 1024 }); return await readFile(join(dir, "thea.tgz"));
  } finally { await rm(dir, { recursive: true, force: true }); }
}
export async function encrypt(data: Uint8Array, recipient: string): Promise<Uint8Array> { const age = new Encrypter(); age.addRecipient(recipient); return age.encrypt(data); }
export async function decrypt(data: Uint8Array, key: string): Promise<Uint8Array> { const age = new Decrypter(); age.addIdentity(key); return age.decrypt(data); }
/** Unpacks into an empty folder and checks both databases. It never touches a running Thea. */
export async function unpack(data: Uint8Array, dir: string): Promise<{ made: string; turns: number }> {
  await mkdir(dir, { recursive: true, mode: 0o700 }); if ((await readdir(dir)).length) throw new Error("Choose an empty folder to restore into.");
  const file = join(dir, "thea.tgz"); await writeFile(file, data, { mode: 0o600 }); await exec("tar", ["-xzf", file, "-C", dir]); await rm(file);
  const root = join(dir, "thea"); let turns = 0;
  for (const path of [join(root, "thea.db"), ...(await readdir(join(root, "vikunja")).catch(() => [])).filter(name => name.endsWith(".db")).map(name => join(root, "vikunja", name))]) {
    // Opened normally so closing it tidies up after itself.
    const db = new DatabaseSync(path); try { if (db.prepare("PRAGMA quick_check").get()!.quick_check !== "ok") throw new Error("A database in this backup is damaged."); if (path.endsWith("thea.db")) turns = Number(db.prepare("SELECT count(*) AS n FROM turns").get()!.n); } finally { db.close(); }
  }
  return { made: JSON.parse(await readFile(join(root, "about.json"), "utf8")).made, turns };
}

export class BackupError extends Error { status = 400; }
export class Vault {
  constructor(private account: string, private token: () => Promise<string>, private send: typeof fetch = fetch) { if (!/^[a-z0-9]{3,24}$/.test(account)) throw new BackupError("Enter a storage account name: 3 to 24 small letters and digits."); }
  private async call(path: string, init: RequestInit = {}): Promise<Response> {
    let response: Response; try { response = await this.send(`https://${this.account}.blob.core.windows.net/backups${path}`, { ...init, headers: { Authorization: "Bearer " + await this.token(), "x-ms-version": "2024-11-04", ...init.headers }, signal: AbortSignal.timeout(300_000) }); } catch { throw new BackupError(`No storage account called ${this.account} answered.`); }
    const code = response.headers.get("x-ms-error-code") || "";
    if (code === "AuthorizationFailure") throw new BackupError("The storage refused this server's network. Allow it in the account's networking settings, or move the server onto its network.");
    if (code === "AuthorizationPermissionMismatch") throw new BackupError("This Azure sign-in may not write to that storage. It needs the Storage Blob Data Contributor role.");
    if (code === "ContainerNotFound") throw new BackupError("That storage account has no container called backups.");
    if (!response.ok) throw new Error(`Azure storage answered ${response.status} ${code}`.trim()); return response;
  }
  async put(name: string, data: Uint8Array) { await this.call("/" + name, { method: "PUT", body: data as BodyInit, headers: { "x-ms-blob-type": "BlockBlob", "If-None-Match": "*", "Content-Type": "application/octet-stream" } }); }
  async get(name: string): Promise<Uint8Array> { return new Uint8Array(await (await this.call("/" + name)).arrayBuffer()); }
  async list(): Promise<string[]> { return [...(await (await this.call("?restype=container&comp=list")).text()).matchAll(/<Name>([^<]+)<\/Name>/g)].map(match => match[1]!).sort(); }
}
export const backupName = (now: number) => "thea-" + new Date(now).toISOString().slice(0, 19).replace(/[:T]/g, "-") + ".tgz.age";
export async function backUp(source: Source, vault: Vault, recipient: string, now = Date.now()): Promise<{ name: string; bytes: number }> {
  const sealed = await encrypt(await pack(source), recipient), name = backupName(now); await vault.put(name, sealed); return { name, bytes: sealed.byteLength };
}

interface State { last?: number; failures?: number; retry?: number; warned?: number; error?: string }
const HOUR = 3600_000;
/** Backs up once a night, after 3:00 on the owner's clock, and speaks up if that stops working. */
export class NightlyBackup {
  private state: State; private timer?: ReturnType<typeof setInterval>; private running?: Promise<void>; private closed = false;
  constructor(private store: Store, private make: () => Promise<unknown>, private timezone: () => string | undefined, private warn: (text: string) => void, private log: (event: string) => void = () => {}, private now: () => number = Date.now) {
    const row = store.db.prepare("SELECT value FROM settings WHERE key='backup'").get(); this.state = row ? JSON.parse(String(row.value)) : {};
  }
  health() { return { state: this.state.failures ? "failing" : this.state.last ? "ok" : "waiting", last: this.state.last, ...(this.state.error ? { error: this.state.error } : {}) }; }
  private night(time: number) { return new Intl.DateTimeFormat("en-CA", { timeZone: this.timezone(), dateStyle: "short" }).format(time - 3 * HOUR); }
  private save(state: State) { this.state = state; this.store.db.prepare("INSERT INTO settings(key,value) VALUES('backup',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(state)); }
  /** Off until someone turns it on. */
  active: () => boolean = () => true;
  /** Backs up straight away, whatever the time, and says how it went. */
  async runNow(): Promise<void> { await this.running; if (this.closed) return; await this.go(false); if (this.state.failures) throw new BackupError(this.state.error || "The backup failed."); }
  tick(): Promise<void> {
    if (this.running) return this.running; const now = this.now();
    if (this.closed || !this.active() || this.state.retry && now < this.state.retry || this.state.last && this.night(this.state.last) === this.night(now)) return Promise.resolve();
    return this.go(true);
  }
  private go(warn: boolean): Promise<void> {
    const now = this.now();
    return this.running = this.make().then(() => { if (!this.closed) { this.save({ last: this.now() }); this.log("backup_done"); } }, error => {
      if (this.closed) return; const failures = (this.state.failures ?? 0) + 1, tell = warn && failures >= 3 && now - (this.state.warned ?? 0) > 24 * HOUR;
      this.save({ ...this.state, failures, retry: now + HOUR, error: error instanceof Error ? error.message.slice(0, 200) : "Unknown error", ...(tell ? { warned: now } : {}) }); this.log("backup_failed");
      if (tell) this.warn("My nightly backup is failing" + (this.state.last ? ", and the last good one was " + new Intl.DateTimeFormat("en-GB", { dateStyle: "long", timeZone: this.timezone() }).format(this.state.last) : "") + ". " + this.state.error);
    }).finally(() => { this.running = undefined; });
  }
  succeeded() { this.save({ last: this.now() }); }
  start() { this.timer = setInterval(() => void this.tick(), 5 * 60_000); this.timer.unref(); void this.tick(); }
  async close() { this.closed = true; clearInterval(this.timer); await this.running; }
}

interface Config { account?: string; recipient?: string; enabled?: boolean }
/** What the app can see and change. The recovery key is returned once and never kept. */
export class Backups {
  readonly nightly: NightlyBackup; private config: Config; private busy = false;
  constructor(private store: Store, private source: Source, private vault: (account: string) => Vault, defaults: { account?: string; recipient?: string }, timezone: () => string | undefined, warn: (text: string) => void, log: (event: string) => void = () => {}) {
    const row = store.db.prepare("SELECT value FROM settings WHERE key='backup-config'").get();
    this.config = row ? JSON.parse(String(row.value)) : { ...defaults, enabled: !!(defaults.account && defaults.recipient) };
    this.nightly = new NightlyBackup(store, async () => backUp(this.source, this.vault(this.config.account!), this.config.recipient!), timezone, warn, log); this.nightly.active = () => this.on();
  }
  private on() { return !!(this.config.enabled && this.config.account && this.config.recipient) && !this.busy; }
  private save(config: Config, action: string) { this.config = config; this.store.transaction(() => { this.store.db.prepare("INSERT INTO settings(key,value) VALUES('backup-config',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(config)); this.store.decision("owner", "backup", action, { account: config.account, enabled: !!config.enabled }); }); }
  view() { const { state, last, error } = this.nightly.health(); return { enabled: !!this.config.enabled, ready: !!(this.config.account && this.config.recipient), account: this.config.account || "", state: this.config.enabled ? state : "off", last, ...(this.config.enabled && error ? { error } : {}) }; }
  health() { const { state, last } = this.view(); return { state, last }; }
  /** Proves the whole round trip with a new key before anything is saved. */
  async setup(account: unknown): Promise<string> {
    if (this.busy) throw new BackupError("A backup is already being set up."); if (typeof account !== "string") throw new BackupError("Enter a storage account name.");
    this.busy = true; const dir = await mkdtemp(join(tmpdir(), "thea-restore-"));
    try {
      const name = account.trim().toLowerCase(), vault = this.vault(name), key = await generateX25519Identity(), recipient = await identityToRecipient(key), made = await backUp(this.source, vault, recipient);
      await unpack(await decrypt(await vault.get(made.name), key), join(dir, "check"));
      this.save({ account: name, recipient, enabled: true }, "backup_set_up"); this.nightly.succeeded(); return key;
    } finally { this.busy = false; await rm(dir, { recursive: true, force: true }); }
  }
  turn(on: unknown) {
    if (typeof on !== "boolean") throw new BackupError("Expected on or off."); if (on && !(this.config.account && this.config.recipient)) throw new BackupError("Set up a storage account first.");
    this.save({ ...this.config, enabled: on }, on ? "backup_on" : "backup_off"); if (on) void this.nightly.tick();
  }
  async now() { if (!this.on()) throw new BackupError("Backups are off."); await this.nightly.runNow(); }
}
