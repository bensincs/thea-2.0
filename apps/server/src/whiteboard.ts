import { existsSync, readdirSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";
import type { Store } from "@thea/db";
import { redact } from "@thea/policy";
import type { Annotation, WhiteboardView } from "@thea/shared";
import { draw, excalidraw, fontFace, plan, type Sketch } from "./sketch.js";

export class AnnotationError extends Error { status = 400; }
interface Pack { icons: Record<string, { body: string; width?: number; height?: number }>; aliases?: Record<string, { parent: string }>; width?: number; height?: number }
/** General icons by plain name, logos as logo:name, and any folder of SVG files in .local/icons as folder:name. */
export class Icons {
  private packs = new Map<string, Pack>(); private folders = new Map<string, Set<string>>(); private names?: string[];
  constructor(private dir?: string) {
    const load = createRequire(import.meta.url); for (const [prefix, file] of [["", "@iconify-json/lucide/icons.json"], ["logo", "@iconify-json/logos/icons.json"]] as const) this.packs.set(prefix, load(file) as Pack);
    if (dir && existsSync(dir)) for (const entry of readdirSync(dir, { withFileTypes: true })) if (entry.isDirectory() && /^[a-z0-9-]+$/.test(entry.name) && entry.name !== "logo") this.folders.set(entry.name, new Set(readdirSync(join(dir, entry.name)).filter(file => /^[a-z0-9-]+\.svg$/.test(file)).map(file => file.slice(0, -4))));
  }
  private all() { return this.names ??= [...[...this.packs].flatMap(([prefix, pack]) => Object.keys(pack.icons).map(name => prefix ? prefix + ":" + name : name)), ...[...this.folders].flatMap(([prefix, names]) => [...names].map(name => prefix + ":" + name))]; }
  find(query: string, limit = 24): string[] {
    const words = query.toLowerCase().split(/[^a-z0-9]+/).filter(Boolean); if (!words.length) return [];
    return this.all().map(name => { const parts = name.split(/[:-]/), hits = words.filter(word => name.includes(word)).length, exact = words.filter(word => parts.includes(word) || parts.includes(word + "s")).length; return { name, score: hits * 10 + exact * 6 - name.length / 12 }; }).filter(row => row.score >= 9).sort((a, b) => b.score - a.score).slice(0, limit).map(row => row.name);
  }
  svg(wanted: string): string | undefined {
    const [prefix, name] = wanted.includes(":") ? [wanted.slice(0, wanted.indexOf(":")), wanted.slice(wanted.indexOf(":") + 1)] : ["", wanted];
    if (this.folders.get(prefix)?.has(name)) return readFileSync(join(this.dir!, prefix, name + ".svg"), "utf8").replace(/<\?xml[^>]*>|<!--[\s\S]*?-->|<(title|desc|metadata)\b[\s\S]*?<\/\1>/g, "").replace(/<svg\b([^>]*)>/, (_all, rest: string) => `<svg${rest.replace(/\s(width|height|class)="[^"]*"/g, "")} class="icon">`);
    const pack = this.packs.get(prefix), icon = pack && (Object.hasOwn(pack.icons, name) ? pack.icons[name] : pack.aliases && Object.hasOwn(pack.aliases, name) ? pack.icons[pack.aliases[name]!.parent] : undefined);
    return icon && `<svg xmlns="http://www.w3.org/2000/svg" class="icon" viewBox="0 0 ${icon.width ?? pack!.width ?? 24} ${icon.height ?? pack!.height ?? 24}">${icon.body}</svg>`;
  }
}
/** Removes anything that could run, or fetch from elsewhere. The app blocks both again when it draws. */
export function clean(html: string): string {
  return html.replace(/<!--[\s\S]*?-->/g, "").replace(/<(script|iframe|object|embed|noscript|template|title)\b[\s\S]*?(<\/\1\s*>|$)/gi, "").replace(/<\/?(script|iframe|object|embed|link|meta|base|form|input|button|video|audio|source|html|head|body|foreignObject)\b[^>]*>/gi, "").replace(/<!doctype[^>]*>/gi, "")
    .replace(/\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/gi, "").replace(/\s(src|href|xlink:href|srcset|poster|action|data)\s*=\s*("(?!data:image\/|#)[^"]*"|'(?!data:image\/|#)[^']*'|(?!["'])[^\s>]+)/gi, "").replace(/@import[^;]*;?/gi, "").replace(/url\(\s*(['"]?)(?!data:image\/|#)[^)]*\)/gi, "none").replace(/javascript:/gi, "");
}
export function annotation(input: { html?: unknown; width?: unknown }, icons: Icons, now = Date.now()): Annotation {
  if (typeof input.html !== "string" || !input.html.trim()) throw new AnnotationError("Give the HTML to show."); if (input.html.length > 40_000) throw new AnnotationError("That is too much for a webcam picture. Keep it under 40,000 characters.");
  const width = input.width === undefined ? "medium" : input.width; if (width !== "small" && width !== "medium" && width !== "large") throw new AnnotationError("Width is small, medium or large.");
  const missing = new Set<string>(); let ends: number | undefined;
  const html = clean(redact(input.html)).replace(/<(i|span|div)\b([^>]*?)\sdata-icon\s*=\s*["']([^"']+)["']([^>]*)>\s*(<\/\1>)?/gi, (_all, _tag, before: string, name: string, after: string) => {
    const svg = icons.svg(name.trim().toLowerCase()); if (!svg) { missing.add(name); return ""; }
    const rest = before + after, extra = /class\s*=\s*["']([^"']*)["']/i.exec(rest)?.[1], style = /style\s*=\s*["']([^"']*)["']/i.exec(rest)?.[1]; return svg.replace('class="icon"', `class="icon${extra ? " " + extra.replace(/"/g, "") : ""}"${style ? ` style="${style.replace(/"/g, "'")}"` : ""}`);
  }).replace(/data-countdown\s*=\s*["']?(\d+)["']?/gi, (_all, seconds: string) => { const at = now + Math.min(86_400, Number(seconds)) * 1000; ends = Math.max(ends ?? 0, at); return `data-ends="${at}"`; });
  if (missing.size) throw new AnnotationError("There is no icon called " + [...missing].slice(0, 5).map(name => `${name} (try ${icons.find(name.replace(/[:-]/g, " "), 5).join(", ") || "find_icons"})`).join("; ") + ".");
  if (!html.replace(/<style[\s\S]*?<\/style>/gi, "").replace(/<(?!svg|img)[^>]*>/gi, "").trim()) throw new AnnotationError("There is nothing visible in that HTML.");
  return { html, width, ...(ends ? { ends } : {}) };
}
type Made = { kind: "html" | "sketch"; input: Record<string, unknown>; at: number };
/** Thea's one whiteboard. It is always there and keeps what is on it. Showing it in the camera picture is separate, so
 *  something private written earlier can never appear in a meeting by itself. */
export class Whiteboard {
  changed: (view: WhiteboardView) => void = () => {};
  /** True while a call is in meeting mode. */
  meeting: () => boolean = () => false;
  private on: boolean; private presented = false; private made?: Made; private content?: Annotation; private drawn?: Sketch;
  constructor(private store: Store, readonly icons: Icons) {
    const read = (key: string) => store.db.prepare("SELECT value FROM settings WHERE key=?").get(key)?.value; this.on = read("annotations") === "1";
    try { const kept = read("whiteboard"); if (kept) this.make(JSON.parse(String(kept)) as Made); } catch { /* A board an older version could not redraw starts empty. */ }
  }
  private write(key: string, value: string) { this.store.db.prepare("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(key, value); }
  private make(made: Made) {
    if (made.kind === "html") { this.content = annotation(made.input, this.icons, made.at); this.drawn = undefined; }
    else { const sketch = plan(made.input, this.icons); this.drawn = sketch; this.content = { html: fontFace() + draw(sketch, this.icons), width: sketch.width > 760 ? "large" : "medium", paper: true }; }
    this.made = made;
  }
  view(): WhiteboardView { return { on: this.on, live: this.on && this.presented && !!this.content && this.meeting(), ...(this.content ? { content: this.content } : {}) }; }
  turn(on: unknown) { if (typeof on !== "boolean") throw new AnnotationError("Expected on or off."); if (on === this.on) return; this.on = on; if (!on) this.presented = false; this.write("annotations", on ? "1" : "0"); this.changed(this.view()); }
  /** Puts new content up. What is asked for in a meeting is meant for the meeting. */
  put(kind: Made["kind"], input: unknown): WhiteboardView {
    this.make({ kind, input: input as Record<string, unknown>, at: Date.now() }); this.write("whiteboard", JSON.stringify(this.made)); this.presented = this.on && this.meeting(); const view = this.view(); this.changed(view); return view;
  }
  present(show: unknown): WhiteboardView {
    if (typeof show !== "boolean") throw new AnnotationError("Expected on or off.");
    if (show) { if (!this.content) throw new AnnotationError("The whiteboard is empty."); if (!this.meeting()) throw new AnnotationError("The whiteboard only goes on camera during a call in Meeting mode."); if (!this.on) throw new AnnotationError("Showing the whiteboard on camera is switched off in Thea's menu."); }
    if (this.presented !== show) { this.presented = show; this.changed(this.view()); } return this.view();
  }
  /** Off the camera when a meeting is over. What is written stays. */
  meetingEnded() { if (this.presented) { this.presented = false; this.changed(this.view()); } }
  clear() { if (!this.content) return; this.content = undefined; this.made = undefined; this.drawn = undefined; this.presented = false; this.store.db.prepare("DELETE FROM settings WHERE key='whiteboard'").run(); this.changed(this.view()); }
  /** What is up, in the words it was asked for, so it can be changed. */
  describe(): string { return !this.made ? "It is empty." : this.made.kind === "sketch" ? "On it now, made with sketch_on_whiteboard: " + JSON.stringify(this.made.input).slice(0, 8000) : "On it now, made with write_on_whiteboard:\n" + String(this.made.input.html).slice(0, 8000); }
  file(): object { if (!this.drawn) throw new AnnotationError("There is no sketch on the whiteboard to save."); return excalidraw(this.drawn, this.icons); }
}
