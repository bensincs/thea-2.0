import { DEFAULT_SOUL, MEMORY_KINDS, type IdentityView, type Memory, type MemoryKind } from "@thea/shared";
import type { Store } from "./index.js";

export class IdentityError extends Error { status = 400; }
const LIMIT = 300;
/** Who Thea is, who she belongs to, and what she has learned about them. */
export class Identity {
  private data: { timezone?: string; name?: string; soul?: string; memories: Memory[]; next: number };
  /** False while background work runs, so workers, web pages and job results can never teach her anything. */
  mayLearn: () => boolean = () => true;
  changed: (what: "name" | "soul" | "memories") => void = () => {};
  constructor(private store: Store) {
    const row = store.db.prepare("SELECT value FROM settings WHERE key='identity'").get();
    this.data = row ? JSON.parse(String(row.value)) : { memories: [], next: 1 };
  }
  private save(actor: string, action: string, details: object, what: "name" | "soul" | "memories") {
    this.store.transaction(() => {
      this.store.db.prepare("INSERT INTO settings(key,value) VALUES('identity',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(this.data));
      // Record that something changed, not the private text, so forgetting really forgets.
      this.store.decision(actor, "identity", action, details);
    });
    this.changed(what);
  }
  view(): IdentityView { return { timezone: this.data.timezone, name: this.data.name, soul: this.data.soul || DEFAULT_SOUL, custom: !!this.data.soul, memories: [...this.data.memories] }; }
  setName(value: unknown, actor = "owner") {
    const name = clean(value, 60, "a name");
    if (name === this.data.name) return;
    this.data = { ...this.data, name }; this.save(actor, "owner_name", {}, "name");
  }
  /** Follows whichever device they used last, so times always mean their own clock. */
  setTimezone(value: unknown): boolean {
    if (typeof value !== "string" || value.length > 60) return false;
    try { new Intl.DateTimeFormat("en", { timeZone: value }); } catch { return false; }
    if (value !== this.data.timezone) { this.data = { ...this.data, timezone: value }; this.save("owner", "timezone", {}, "memories"); }
    return true;
  }
  localTime(now = new Date()): string | undefined { return this.data.timezone ? new Intl.DateTimeFormat("en-GB", { dateStyle: "full", timeStyle: "short", timeZone: this.data.timezone }).format(now) + " (" + this.data.timezone + ")" : undefined; }
  /** An empty soul restores the original. */
  setSoul(value: unknown, actor = "owner") {
    if (typeof value !== "string" || value.length > 4000) throw new IdentityError("Her soul can be at most 4000 characters.");
    this.data = { ...this.data, soul: value.trim() && value.trim() !== DEFAULT_SOUL ? value.trim() : undefined }; this.save(actor, "soul", {}, "soul");
  }
  remember(value: unknown, kind: unknown = "other", replaces?: unknown, actor = "owner"): Memory {
    const text = clean(value, 500, "one short fact"), type = MEMORY_KINDS.includes(kind as MemoryKind) ? kind as MemoryKind : "other";
    const old = replaces === undefined ? undefined : this.data.memories.find(item => item.id === replaces);
    if (replaces !== undefined && !old) throw new IdentityError("That memory no longer exists.");
    const same = this.data.memories.find(item => item !== old && item.text.toLowerCase() === text.toLowerCase()); if (same) return same;
    if (!old && this.data.memories.length >= LIMIT) throw new IdentityError("Memory is full. Replace or forget something first.");
    const memory = { id: old?.id ?? this.data.next, kind: type, text, updated: Date.now() };
    this.data = { ...this.data, next: old ? this.data.next : this.data.next + 1, memories: [...this.data.memories.filter(item => item !== old), memory] };
    this.save(actor, old ? "memory_replaced" : "memory_added", { id: memory.id }, "memories"); return memory;
  }
  forget(id: unknown, actor = "owner") {
    const memories = this.data.memories.filter(item => item.id !== id);
    if (memories.length === this.data.memories.length) throw new IdentityError("That memory no longer exists.");
    this.data = { ...this.data, memories }; this.save(actor, "memory_forgotten", { id }, "memories");
  }
  recall(query: string): Memory[] {
    const words = query.toLowerCase().split(/\W+/).filter(word => word.length > 2);
    return this.data.memories.map(item => ({ item, hits: words.filter(word => item.text.toLowerCase().includes(word)).length })).filter(row => row.hits).sort((a, b) => b.hits - a.hits || b.item.updated - a.item.updated).slice(0, 30).map(row => row.item);
  }
}
function clean(value: unknown, max: number, wanted: string): string {
  const text = typeof value === "string" ? value.replace(/\s+/g, " ").trim() : "";
  if (!text || text.length > max) throw new IdentityError(`Enter ${wanted}, at most ${max} characters.`);
  return text;
}
