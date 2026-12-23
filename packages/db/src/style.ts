import { DEFAULT_STYLE, type StyleView } from "@thea/shared";
import type { Store } from "./index.js";
export class StyleError extends Error { status = 400; }
const hex = (value: unknown, what: string) => { if (typeof value !== "string" || !/^#[0-9a-f]{6}$/i.test(value)) throw new StyleError(`${what} must be a colour like #A082FF.`); return value.toUpperCase(); };
const between = (value: unknown, min: number, max: number, what: string) => { if (typeof value !== "number" || !Number.isFinite(value) || value < min || value > max) throw new StyleError(`${what} must be between ${min} and ${max}.`); return Math.round(value * 1000) / 1000; };
const known = (value: object, allowed: object) => { const odd = Object.keys(value).find(key => !Object.hasOwn(allowed, key)); if (odd) throw new StyleError(`Unknown setting ${odd.slice(0, 40)}.`); };
const isObject = (value: unknown): value is Record<string, unknown> => !!value && typeof value === "object" && !Array.isArray(value);
/** How she looks and what her webcam banner says, the same on every device. */
export class Style {
  changed: (style: StyleView) => void = () => {};
  private saved: { look?: Partial<StyleView["look"]>; banner?: Partial<StyleView["banner"]> };
  constructor(private store: Store) { const row = store.db.prepare("SELECT value FROM settings WHERE key='style'").get(); this.saved = row ? JSON.parse(String(row.value)) : {}; }
  view(): StyleView { return { look: { ...DEFAULT_STYLE.look, ...this.saved.look }, banner: { ...DEFAULT_STYLE.banner, ...this.saved.banner } }; }
  /** Null puts a part back to the original. */
  update(input: { look?: unknown; banner?: unknown }, actor = "owner"): StyleView {
    const next = { ...this.saved }, before = JSON.stringify(this.view());
    if (input.look === null) delete next.look;
    else if (input.look !== undefined) {
      if (!isObject(input.look)) throw new StyleError("Expected a look."); known(input.look, DEFAULT_STYLE.look); const { color, head } = input.look;
      next.look = { ...next.look, ...(color !== undefined ? { color: hex(color, "Her colour") } : {}), ...(head !== undefined ? { head: between(head, 0.4, 1.2, "Head size") } : {}) };
    }
    if (input.banner === null) delete next.banner;
    else if (input.banner !== undefined) {
      if (!isObject(input.banner)) throw new StyleError("Expected a banner."); known(input.banner, DEFAULT_STYLE.banner); const { text, color, size, shape, icon } = input.banner;
      if (text !== undefined && (typeof text !== "string" || !text.trim() || text.length > 120)) throw new StyleError("Write 1 to 120 characters for the banner.");
      if (shape !== undefined && !["bar", "pill", "sign"].includes(shape as string)) throw new StyleError("The banner is a bar, a pill or a sign.");
      if (icon !== undefined && typeof icon !== "boolean") throw new StyleError("Expected icon to be on or off.");
      next.banner = { ...next.banner, ...(text !== undefined ? { text: (text as string).replace(/\s+/g, " ").trim() } : {}), ...(color !== undefined ? { color: hex(color, "The banner's colour") } : {}), ...(size !== undefined ? { size: between(size, 0.6, 1.8, "Banner size") } : {}), ...(shape !== undefined ? { shape: shape as "bar" | "pill" | "sign" } : {}), ...(icon !== undefined ? { icon: icon as boolean } : {}) };
    }
    this.saved = next; const view = this.view(); if (JSON.stringify(view) === before) return view;
    this.store.transaction(() => { this.store.db.prepare("INSERT INTO settings(key,value) VALUES('style',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(next)); this.store.decision(actor, "style", "style_changed"); });
    this.changed(view); return view;
  }
}
