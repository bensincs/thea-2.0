import { Cron } from "croner";
import type { Store } from "@thea/db";
import { redact } from "@thea/policy";
import type { Reminder } from "@thea/shared";

export class ScheduleError extends Error { status = 400; }
/** Something whose time has come. Kept until it has been said or sent, so a restart cannot lose it. */
interface Due { id: string; text: string; task?: boolean; due: number; to?: string; started?: boolean; result?: string; shown?: boolean; retry?: number }
interface Data { next: number; reminders: Reminder[]; due: Due[] }
export interface Delivery {
  /** The owner's own time zone, from the device they used last. */
  timezone(): string | undefined;
  /** Says it in the open call. False when there is none, or it could not be fitted in. */
  speak(text: string): Promise<boolean>;
  /** The owner's WhatsApp, to tell their reminders from someone else's. */
  owner(): string | undefined;
  /** Queues a WhatsApp message. False when it cannot be sent there. */
  message(id: string, text: string, to?: string): boolean;
  /** A notification on connected apps. */
  show(id: string, text: string): void;
  /** Runs a scheduled task and returns what to tell the owner. */
  run(task: string): Promise<string>;
}
const LIMIT = 100, LATE = 2 * 3600_000, GAP = 5 * 60_000;
export class Schedules {
  /** False while background work runs, so nothing but a person can schedule anything. */
  mayChange: () => boolean = () => true;
  private data: Data; private timer?: ReturnType<typeof setInterval>; private busy = new Set<string>(); private closed = false; private zone?: string;
  constructor(private store: Store, private delivery: Delivery, private now: () => number = Date.now) {
    const row = store.db.prepare("SELECT value FROM settings WHERE key='schedules'").get();
    this.data = row ? JSON.parse(String(row.value)) : { next: 1, reminders: [], due: [] };
    // A task may already have acted before a restart. Never run it twice; say so instead.
    for (const item of this.data.due) if (item.task && item.started && !item.result) item.result = `I was interrupted while doing this: ${item.text}. Check what happened before asking me again.`;
  }
  private save() { this.store.db.prepare("INSERT INTO settings(key,value) VALUES('schedules',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(this.data)); }
  list(): (Reminder & { when: string })[] { return [...this.data.reminders].sort((a, b) => a.next - b.next).map(item => ({ ...item, when: this.when(item.next) })); }
  when(time: number): string { return new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit", timeZone: this.delivery.timezone() }).format(time); }
  private runs(pattern: string, count: number, from: number): number[] {
    if (pattern.trim().split(/\s+/).length !== 5) throw new ScheduleError("Use a five-field cron pattern.");
    try { return new Cron(pattern, { timezone: this.delivery.timezone(), paused: true }).nextRuns(count, new Date(from)).map(date => date.getTime()); } catch { throw new ScheduleError("That repeating pattern is not valid."); }
  }
  add(input: { text: string; at?: string; inMinutes?: number; cron?: string; task?: boolean; to?: string }): Reminder & { when: string } {
    const text = redact(input.text.replace(/\s+/g, " ").trim()), now = this.now();
    if (!text || text.length > 1000) throw new ScheduleError("Say what to remember, in at most 1000 characters.");
    if ([input.at, input.inMinutes, input.cron].filter(value => value !== undefined).length !== 1) throw new ScheduleError("Give exactly one of at, inMinutes or cron.");
    if (input.inMinutes === undefined && !this.delivery.timezone()) throw new ScheduleError("Your owner's time zone is not known. Ask where they are and save it with update_identity first.");
    if (this.data.reminders.length >= LIMIT) throw new ScheduleError("There are already 100 reminders. Cancel some first.");
    let next: number;
    if (input.cron !== undefined) {
      const runs = this.runs(input.cron, 12, now); if (!runs.length) throw new ScheduleError("That pattern never happens.");
      if (runs.some((run, index) => index > 0 && run - runs[index - 1]! < GAP)) throw new ScheduleError("Repeat at most every five minutes.");
      next = runs[0]!;
    } else if (input.inMinutes !== undefined) next = now + input.inMinutes * 60_000;
    else {
      if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d)?$/.test(input.at!)) throw new ScheduleError("Give at as local time without an offset, like 2027-01-31T17:00.");
      const run = new Cron(input.at!.length === 16 ? input.at + ":00" : input.at!, { timezone: this.delivery.timezone(), paused: true }).nextRun(new Date(now)); if (!run) throw new ScheduleError("That time has already passed.");
      next = run.getTime();
    }
    if (!Number.isFinite(next) || next <= now || next > now + 5 * 366 * 86_400_000) throw new ScheduleError("Choose a time within the next five years.");
    const item: Reminder = { id: this.data.next++, text, next, created: now, ...(input.cron !== undefined ? { cron: input.cron.trim() } : {}), ...(input.task ? { task: true } : {}), ...(input.to ? { to: input.to } : {}) };
    this.data.reminders.push(item); this.store.transaction(() => { this.save(); this.store.decision("thea", "schedule:" + item.id, "schedule_added", { next, cron: item.cron, task: !!item.task }); });
    return { ...item, when: this.when(next) };
  }
  cancel(id: unknown, actor = "thea") {
    const reminders = this.data.reminders.filter(item => item.id !== id); if (reminders.length === this.data.reminders.length) throw new ScheduleError("That reminder no longer exists.");
    this.data.reminders = reminders; this.store.transaction(() => { this.save(); this.store.decision(actor, "schedule:" + id, "schedule_cancelled"); });
  }
  start() { this.timer = setInterval(() => this.tick(), 1000); this.timer.unref(); this.tick(); }
  tick() {
    if (this.closed) return; const now = this.now(), zone = this.delivery.timezone();
    // Repeating times follow the owner when they travel; one-off times stay the same instant.
    if (this.zone !== undefined && zone !== this.zone) { for (const item of this.data.reminders) if (item.cron) item.next = this.runs(item.cron, 1, now)[0] ?? item.next; this.save(); }
    this.zone = zone;
    const ready = this.data.reminders.filter(item => item.next <= now);
    if (ready.length) {
      for (const item of ready) {
        // A one-off is always delivered, however late. A repeat missed by hours waits for its next turn.
        if (!item.cron || now - item.next < LATE) this.data.due.push({ id: item.id + ":" + item.next, text: item.text, due: item.next, ...(item.task ? { task: true } : {}), ...(item.to ? { to: item.to } : {}) });
        if (item.cron) item.next = this.runs(item.cron, 1, now)[0] ?? Infinity;
      }
      this.data.reminders = this.data.reminders.filter(item => item.next > now && Number.isFinite(item.next)); this.save();
    }
    for (const item of this.data.due) if (!this.busy.has(item.id) && (item.retry ?? 0) <= now) { this.busy.add(item.id); void this.deliver(item).catch(() => { item.retry = this.now() + 60_000; }).finally(() => this.busy.delete(item.id)); }
  }
  private async deliver(item: Due) {
    if (item.task && item.result === undefined) {
      item.started = true; this.save();
      const result = await this.delivery.run(item.text).catch(() => `I could not finish this: ${item.text}. Check what happened before asking me again.`);
      if (this.closed) return; item.result = redact(result); this.save();
    }
    const late = this.now() - item.due > 10 * 60_000 && !item.task ? ` This was due ${this.when(item.due)}.` : "", text = (item.task ? item.result! : "Reminder: " + item.text) + late;
    const mine = !item.to || item.to === this.delivery.owner();
    if (mine && await this.delivery.speak(text)) { this.done(item); return; }
    if (this.closed) return;
    if (mine && !item.shown) { item.shown = true; this.save(); this.delivery.show(item.id, text); }
    if (this.delivery.message(item.id, text, item.to)) { this.done(item); return; }
    // Someone whose number was removed gets nothing. For the owner, keep trying until there is a way to tell them.
    if (!mine) { this.done(item); return; }
    item.retry = this.now() + 5000;
  }
  private done(item: Due) { this.data.due = this.data.due.filter(other => other !== item); this.save(); }
  close() { this.closed = true; clearInterval(this.timer); }
}
