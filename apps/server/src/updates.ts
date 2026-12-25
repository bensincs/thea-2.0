import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import type { Store } from "@thea/db";
import { API, latest, newer, type Latest } from "./version.js";

export interface Step { version: string; state: "preparing" | "waiting" | "switching" | "done" | "failed"; message?: string; time: number }
export interface Updater { step(): Step | undefined; start(found: Latest, by: "owner" | "automatic"): Promise<void> }
export class UpdateError extends Error { constructor(message: string, readonly status = 409) { super(message); } }
const write = (file: string, value: unknown) => { mkdirSync(dirname(file), { recursive: true, mode: 0o700 }); const next = `${file}.${randomUUID()}.tmp`; writeFileSync(next, JSON.stringify(value), { mode: 0o600 }); renameSync(next, file); };
const read = <T>(file: string) => { try { return JSON.parse(readFileSync(file, "utf8")) as T; } catch { return undefined; } };

const noted = (home: string) => join(home, ".local/update.json");
/** Written by `thea update`, which outlives the server it replaces. */
export const note = (home: string, step: Omit<Step, "time">) => write(noted(home), { ...step, time: Date.now() });
/** For an installed copy: the same `thea update` as in a terminal, which leaves this service by itself. */
export const installedUpdater = (home: string): Updater => ({
  step() { const step = read<Step>(noted(home)); return step && !["done", "failed"].includes(step.state) && Date.now() - step.time > 30 * 60_000 ? { ...step, state: "failed", message: "The update stopped before it finished." } : step; },
  start(found) { return new Promise((done, failed) => {
    note(home, { version: found.version, state: "preparing" }); const child = spawn(join(home, "current/bin/thea"), ["update", found.version], { stdio: "ignore" });
    child.once("error", failed); child.once("exit", code => { if (code) { note(home, { version: found.version, state: "failed", message: "The update could not be started." }); failed(new UpdateError("The update could not be started.", 503)); } else done(); });
  }); },
});
/** For her source code under the supervisor, which checks the signature again, adds her own changes, and tests the result. */
export const sourceUpdater = (home: string, options: { dbPath: string; port: number }): Updater => {
  const releases = join(home, ".local/releases"), folder = join(releases, "requests");
  type Ticket = { created: number; updated?: number; state: string; error?: string; official?: string };
  return {
    step() {
      let tickets: Ticket[] = []; try { tickets = readdirSync(folder).filter(name => name.endsWith(".json")).flatMap(name => read<Ticket>(join(folder, name)) ?? []).filter(ticket => ticket.official); } catch { /* None yet. */ }
      const last = tickets.sort((a, b) => b.created - a.created)[0]; if (!last) return undefined;
      const state = ({ queued: "preparing", preparing: "preparing", ready: "waiting", approved: "waiting", restarting: "switching", live: "done" } as Record<string, Step["state"]>)[last.state] || "failed";
      return { version: last.official!, state, ...(last.error ? { message: last.error } : {}), time: last.updated ?? last.created };
    },
    async start(found, by) {
      const beat = read<{ time: number }>(join(releases, "heartbeat.json")); if (!beat || Date.now() - beat.time > 10_000) throw new UpdateError("She runs from source without her supervisor, so update her with Git.");
      const id = randomUUID(); write(join(folder, id + ".json"), { id, created: Date.now(), state: "queued", goal: "Thea " + found.version, official: found.version, approvedBy: by, reason: by === "owner" ? "Asked for in the app" : "Automatic updates are on", dbPath: options.dbPath, port: options.port });
    },
  };
};

const DAY = 24 * 3600_000;
/** Looks for signed releases, and installs one when asked or at night. */
export class Updates {
  private found?: Latest; private problem?: string; private checked = 0; private timer?: NodeJS.Timeout; private starting = false;
  constructor(private store: Store, private options: { version: string; downloads: string; updater: Updater; timezone(): string; look?: typeof latest; now?: () => number }) {}
  private now() { return this.options.now?.() ?? Date.now(); }
  private saved(): { automatic: boolean; tried?: string } { const row = this.store.db.prepare("SELECT value FROM settings WHERE key='updates'").get(); return { automatic: true, ...(row ? JSON.parse(String(row.value)) : {}) }; }
  private save(change: object) { this.store.db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('updates',?)").run(JSON.stringify({ ...this.saved(), ...change })); }
  private get next() { return this.found && newer(this.found.version, this.options.version) ? this.found : undefined; }
  private get running() { const step = this.options.updater.step(); return !!step && !["done", "failed"].includes(step.state); }
  view() { return { version: this.options.version, api: API, latest: this.next?.version ?? null, checked: this.checked || null, problem: this.problem ?? null, automatic: this.saved().automatic, step: this.options.updater.step() ?? null }; }
  automatic(on: unknown) { if (typeof on !== "boolean") throw new UpdateError("Say true or false.", 400); this.save({ automatic: on }); }
  async check() { try { this.found = await (this.options.look ?? latest)(this.options.downloads); this.problem = undefined; } catch (error) { this.problem = error instanceof Error ? error.message : "Updates could not be checked."; } this.checked = this.now(); }
  async start(by: "owner" | "automatic" = "owner") {
    if (this.starting || this.running) throw new UpdateError("An update is already under way."); this.starting = true;
    try { await this.check(); if (this.problem) throw new UpdateError(this.problem, 503); const next = this.next; if (!next) throw new UpdateError("She is already up to date."); this.save({ tried: next.version }); this.store.decision(by, next.version, "update_started", {}); await this.options.updater.start(next, by); } finally { this.starting = false; }
  }
  /** At night, a day after a release, so a bad one can be withdrawn first. One that failed is not tried again by itself. */
  due(): boolean {
    const saved = this.saved(), next = this.next; if (!saved.automatic || !next || saved.tried === next.version || this.running || this.now() - Date.parse(next.date) < DAY) return false;
    const hour = Number(new Intl.DateTimeFormat("en-GB", { hour: "2-digit", hourCycle: "h23", timeZone: this.options.timezone() }).format(this.now())); return hour >= 2 && hour < 5;
  }
  async tick() { if (this.now() - this.checked > 3 * 3600_000) await this.check(); if (this.due()) await this.start("automatic").catch(() => {}); }
  begin() { void this.tick(); this.timer = setInterval(() => void this.tick(), 20 * 60_000); this.timer.unref(); }
  stop() { clearInterval(this.timer); }
}
