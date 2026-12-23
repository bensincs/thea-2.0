import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import dagre from "@dagrejs/dagre";
import { redact } from "@thea/policy";
import { AnnotationError, type Icons } from "./annotations.js";

// The same engine Excalidraw draws with, so its files and these pictures match.
const rough = createRequire(import.meta.url)("roughjs/bundled/rough.cjs.js") as { generator(): Generator };
interface Options { stroke?: string; fill?: string; fillStyle?: string; strokeWidth?: number; roughness?: number; seed?: number; strokeLineDash?: number[]; hachureGap?: number; fillWeight?: number; disableMultiStroke?: boolean; preserveVertices?: boolean }
interface Generator { path(d: string, o: Options): unknown; ellipse(x: number, y: number, w: number, h: number, o: Options): unknown; polygon(p: [number, number][], o: Options): unknown; curve(p: [number, number][], o: Options): unknown; linearPath(p: [number, number][], o: Options): unknown; toPaths(drawn: unknown): { d: string; stroke: string; strokeWidth: number; fill?: string }[] }

const INK: Record<string, [string, string]> = { black: ["#1e1e1e", "#e9ecef"], blue: ["#1971c2", "#a5d8ff"], green: ["#2f9e44", "#b2f2bb"], red: ["#e03131", "#ffc9c9"], orange: ["#e8590c", "#ffd8a8"], yellow: ["#f08c00", "#ffec99"], violet: ["#6741d9", "#d0bfff"], teal: ["#0c8599", "#99e9f2"] };
export const SKETCH_COLORS = Object.keys(INK);
/** One Excalidraw element. Only the fields that differ from its defaults are worked out here. */
interface Element { id: string; type: "rectangle" | "ellipse" | "diamond" | "arrow" | "line" | "text" | "freedraw" | "image"; x: number; y: number; width: number; height: number; stroke: string; fill?: string; dashed?: boolean; thick?: number; round?: boolean; points?: [number, number][]; text?: string; size?: number; align?: "left" | "center"; heads?: [boolean, boolean]; icon?: string; behind?: boolean }
export interface Sketch { elements: Element[]; width: number; height: number }

const record = (value: unknown, what: string): Record<string, unknown> => { if (!value || typeof value !== "object" || Array.isArray(value)) throw new AnnotationError(`${what} is not valid.`); return value as Record<string, unknown>; };
const list = (value: unknown, max: number, what: string): unknown[] => { if (value === undefined) return []; if (!Array.isArray(value)) throw new AnnotationError(`${what} must be a list.`); if (value.length > max) throw new AnnotationError(`At most ${max} ${what.toLowerCase()} can be read on a webcam.`); return value; };
const words = (value: unknown, max: number): string => { const text = typeof value === "string" ? redact(value.replace(/[ \t]+/g, " ").trim()) : ""; if (text.length > max) throw new AnnotationError(`Keep each piece of text under ${max} characters.`); return text; };
const ink = (value: unknown) => typeof value === "string" && Object.hasOwn(INK, value) ? INK[value]! : INK.black!;
const number = (value: unknown, min: number, max: number) => typeof value === "number" && Number.isFinite(value) ? Math.min(max, Math.max(min, value)) : undefined;
/** Wide enough for Excalifont, which is a little narrower than most. */
const measure = (text: string, size: number) => Math.max(...text.split("\n").map(line => line.length)) * size * 0.56;
function wrap(text: string, chars: number): string { return text.split("\n").flatMap(line => { const out: string[] = []; let now = ""; for (const word of line.split(" ")) { if (now && (now + " " + word).length > chars) { out.push(now); now = word; } else now = now ? now + " " + word : word; } return [...out, now]; }).join("\n"); }
const lines = (text: string) => text.split("\n").length;
const LINE = 1.22;

/** Laid out both ways, keeping whichever fills a widescreen picture better. */
export function plan(input: unknown, icons: Icons): Sketch {
  const across = place(input, icons, "LR"), down = place(input, icons, "TB"), size = (sketch: Sketch) => Math.min(1280 / sketch.width, 720 / sketch.height); return size(down) > size(across) * 1.08 ? down : across;
}
/** Boxes and arrows placed automatically, or free drawing with given positions. */
function place(input: unknown, icons: Icons, rankdir: "LR" | "TB"): Sketch {
  const data = record(input, "The sketch"), elements: Element[] = [], boxes = list(data.boxes, 24, "Boxes").map(item => record(item, "A box")), free = list(data.drawing, 120, "Shapes").map(item => record(item, "A shape"));
  if (!boxes.length && !free.length) throw new AnnotationError("Give boxes to connect, or shapes to draw.");
  const missing: string[] = [], known = (name: unknown) => { if (typeof name !== "string" || !name.trim()) return undefined; const wanted = name.trim().toLowerCase(); if (!icons.svg(wanted)) { missing.push(`${wanted} (try ${icons.find(wanted.replace(/[:-]/g, " "), 4).join(", ") || "find_icons"})`); return undefined; } return wanted; };
  let width = 0, height = 0;
  if (boxes.length) {
    const graph = new dagre.graphlib.Graph({ compound: true, multigraph: true }); graph.setGraph({ rankdir, nodesep: 34, ranksep: rankdir === "LR" ? 74 : 56, marginx: 20, marginy: 20 }); graph.setDefaultEdgeLabel(() => ({}));
    const ids = new Set<string>(), groups = new Map(list(data.groups, 6, "Groups").map(item => { const group = record(item, "A group"), id = words(group.id, 40); return [id, { id, label: words(group.label, 40), color: ink(group.color) }] as const; }));
    for (const group of groups.values()) graph.setNode("group:" + group.id, { label: group.label, paddingTop: 30 });
    const made = boxes.map((box, index) => {
      const id = words(box.id, 40) || words(box.label, 40) || "box" + index; if (ids.has(id)) throw new AnnotationError(`Two boxes are called ${id}.`); ids.add(id);
      const label = wrap(words(box.label, 90), 18), icon = known(box.icon), shape = ["box", "circle", "diamond", "none"].includes(box.shape as string) ? box.shape as string : icon ? "none" : "box", size = 24, tall = label ? lines(label) * size * LINE : 0, w = Math.max(icon ? 92 : 104, measure(label, size) + (shape === "none" ? 10 : 40)) * (shape === "diamond" ? 1.55 : shape === "circle" ? 1.25 : 1), h = (icon ? 66 + (label ? 8 : 0) : 0) + tall + (shape === "none" ? 8 : 34) * (shape === "diamond" ? 2.1 : shape === "circle" ? 1.5 : 1);
      graph.setNode(id, { width: w, height: h }); if (typeof box.group === "string" && groups.has(box.group.trim())) graph.setParent(id, "group:" + box.group.trim()); return { id, label, icon, shape, color: ink(box.color), tinted: box.color !== undefined, size, tall };
    });
    if (missing.length) throw new AnnotationError("There is no icon called " + missing.slice(0, 5).join("; ") + ".");
    const arrows = list(data.arrows, 40, "Arrows").map((item, index) => { const arrow = record(item, "An arrow"), from = words(arrow.from, 40), to = words(arrow.to, 40); if (!ids.has(from) || !ids.has(to)) throw new AnnotationError(`The arrow from ${from || "?"} to ${to || "?"} needs the exact ids of two boxes.`); const label = wrap(words(arrow.label, 50), 16); graph.setEdge(from, to, label ? { width: measure(label, 19) + 14, height: lines(label) * 19 * LINE + 6, labelpos: "c" } : {}, "a" + index); return { from, to, label, name: "a" + index, dashed: arrow.dashed === true, both: arrow.both === true, color: ink(arrow.color) }; });
    dagre.layout(graph); const placed = graph.graph(); width = placed.width ?? 0; height = placed.height ?? 0;
    for (const group of groups.values()) { if (!graph.children("group:" + group.id)?.length) continue; const at = graph.node("group:" + group.id), y = at.y - at.height / 2 - 14, h = at.height + 14; elements.push({ id: "group:" + group.id, type: "rectangle", x: at.x - at.width / 2, y, width: at.width, height: h, stroke: group.color[0], dashed: true, round: true, behind: true }, { id: "group:" + group.id + ":label", type: "text", x: at.x - at.width / 2 + 12, y: y + 7, width: measure(group.label, 19), height: 24, stroke: group.color[0], text: group.label, size: 19, align: "left" }); }
    for (const box of made) {
      const at = graph.node(box.id), x = at.x - at.width / 2, y = at.y - at.height / 2;
      if (box.shape !== "none") elements.push({ id: box.id, type: box.shape === "circle" ? "ellipse" : box.shape === "diamond" ? "diamond" : "rectangle", x, y, width: at.width, height: at.height, stroke: box.color[0], ...(box.tinted ? { fill: box.color[1] } : {}), round: true });
      const all = (box.icon ? 66 + (box.label ? 8 : 0) : 0) + box.tall; let top = at.y - all / 2; if (box.icon) { elements.push({ id: box.id + ":icon", type: "image", x: at.x - 33, y: top, width: 66, height: 66, stroke: box.color[0], icon: box.icon }); top += 74; }
      if (box.label) elements.push({ id: box.id + ":label", type: "text", x: at.x - measure(box.label, box.size) / 2, y: top, width: measure(box.label, box.size), height: box.tall, stroke: box.shape === "none" ? box.color[0] : INK.black![0], text: box.label, size: box.size, align: "center" });
    }
    for (const arrow of arrows) {
      const edge = graph.edge({ v: arrow.from, w: arrow.to, name: arrow.name }) as { points: { x: number; y: number }[]; x?: number; y?: number }, points = edge.points.map(point => [point.x, point.y] as [number, number]); trim(points);
      const [x, y] = points[0]!, xs = points.map(p => p[0]), ys = points.map(p => p[1]); elements.push({ id: arrow.name, type: "arrow", x, y, width: Math.max(...xs) - Math.min(...xs), height: Math.max(...ys) - Math.min(...ys), stroke: arrow.color[0], dashed: arrow.dashed, points: points.map(p => [p[0] - x, p[1] - y]), heads: [arrow.both, true] });
      if (arrow.label && edge.x !== undefined && edge.y !== undefined) elements.push({ id: arrow.name + ":label", type: "text", x: edge.x - measure(arrow.label, 19) / 2, y: edge.y - lines(arrow.label) * 19 * LINE / 2, width: measure(arrow.label, 19), height: lines(arrow.label) * 19 * LINE, stroke: arrow.color[0], text: arrow.label, size: 19, align: "center", fill: "#ffffff" });
    }
  }
  const below = height ? height + 10 : 0;
  free.forEach((shape, index) => {
    const type = shape.type, x = number(shape.x, 0, 2000) ?? 0, y = (number(shape.y, 0, 2000) ?? 0) + below, color = ink(shape.color), base = { id: "shape" + index, x, y, stroke: color[0], ...(shape.fill === true ? { fill: color[1] } : {}), dashed: shape.dashed === true };
    if (type === "text") { const text = words(shape.text, 200), size = number(shape.size, 14, 90) ?? 28; if (text) elements.push({ ...base, fill: undefined, type: "text", width: measure(text, size), height: lines(text) * size * LINE, text, size, align: "left" }); }
    else if (type === "icon") { const icon = known(shape.icon), size = number(shape.width, 24, 400) ?? 80; if (icon) elements.push({ ...base, type: "image", width: size, height: size, icon }); }
    else if (type === "line" || type === "arrow" || type === "freedraw") {
      const points = list(shape.points, 200, "Points").map(point => Array.isArray(point) && number(point[0], -2000, 2000) !== undefined && number(point[1], -2000, 2000) !== undefined ? [Number(point[0]), Number(point[1])] as [number, number] : undefined).filter(point => !!point); if (points.length < 2) throw new AnnotationError("A line needs at least two [x, y] points, measured from its own x and y.");
      elements.push({ ...base, type, width: Math.max(...points.map(p => p[0])) - Math.min(...points.map(p => p[0])), height: Math.max(...points.map(p => p[1])) - Math.min(...points.map(p => p[1])), points, ...(type === "arrow" ? { heads: [false, true] as [boolean, boolean] } : {}) });
    } else if (type === "rectangle" || type === "ellipse" || type === "diamond") {
      const w = number(shape.width, 4, 2000) ?? 120, h = number(shape.height, 4, 2000) ?? 80; elements.push({ ...base, type, width: w, height: h, round: type === "rectangle" });
      const text = wrap(words(shape.text, 120), Math.max(4, Math.floor(w / 14))); if (text) elements.push({ id: base.id + ":label", type: "text", x: x + w / 2 - measure(text, 24) / 2, y: y + h / 2 - lines(text) * 24 * LINE / 2, width: measure(text, 24), height: lines(text) * 24 * LINE, stroke: color[0], text, size: 24, align: "center" });
    } else throw new AnnotationError("Shapes are rectangle, ellipse, diamond, line, arrow, freedraw, text or icon.");
  });
  if (missing.length) throw new AnnotationError("There is no icon called " + missing.slice(0, 5).join("; ") + ".");
  const title = words(data.title, 60); if (title) for (const element of elements) element.y += 58;
  // Everything moves so nothing starts outside the page.
  const edges = elements.map(e => { const xs = e.points?.map(p => p[0]) ?? [0, e.width], ys = e.points?.map(p => p[1]) ?? [0, e.height]; return [e.x + Math.min(...xs), e.y + Math.min(...ys), e.x + Math.max(...xs), e.y + Math.max(...ys)] as const; }), left = Math.min(...edges.map(e => e[0])), top = Math.min(...edges.map(e => e[1])); width = Math.max(...edges.map(e => e[2])) - left; height = Math.max(...edges.map(e => e[3])) - top;
  const inset = 16; for (const element of elements) { element.x += inset - left; element.y += inset - top + (title ? 58 : 0); }
  width = Math.max(width, title ? measure(title, 38) : 0) + inset * 2; height += inset * 2 + (title ? 58 : 0);
  if (title) elements.unshift({ id: "title", type: "text", x: inset, y: inset - 4, width: measure(title, 38), height: 38 * LINE, stroke: INK.black![0], text: title, size: 38, align: "left" });
  return { elements: elements.filter(e => e.behind).concat(elements.filter(e => !e.behind)), width, height };
}
/** Leaves a small gap between an arrow and what it touches. */
function trim(points: [number, number][]) { const pull = (a: number, b: number) => { const from = points[a]!, to = points[b]!, length = Math.hypot(to[0] - from[0], to[1] - from[1]); if (length > 16) points[a] = [from[0] + (to[0] - from[0]) * 6 / length, from[1] + (to[1] - from[1]) * 6 / length]; }; pull(0, 1); pull(points.length - 1, points.length - 2); }
const seed = (id: string) => { let hash = 2166136261; for (const char of id) hash = Math.imul(hash ^ char.charCodeAt(0), 16777619); return (hash >>> 1) % 2 ** 31 || 1; };
const escape = (text: string) => text.replace(/[&<>"']/g, char => `&#${char.charCodeAt(0)};`);
const f = (value: number) => Math.round(value * 100) / 100;

export function draw(sketch: Sketch, icons: Icons): string {
  const pen = rough.generator(), out: string[] = [];
  for (const e of sketch.elements) {
    // The same id always wobbles the same way, so changing one box does not redraw the rest.
    const o: Options = { stroke: e.stroke, strokeWidth: e.thick ?? 2, roughness: 1.15, seed: seed(e.id), preserveVertices: true, ...(e.dashed ? { strokeLineDash: [9, 9], disableMultiStroke: true } : {}), ...(e.fill && e.type !== "text" ? { fill: e.fill, fillStyle: "solid" } : {}) }, { x, y, width: w, height: h } = e; let shape: unknown;
    if (e.type === "text") { const size = e.size!, at = e.align === "center" ? x + w / 2 : x; if (e.fill) out.push(`<rect x="${f(x - 6)}" y="${f(y - 2)}" width="${f(w + 12)}" height="${f(h + 4)}" fill="${e.fill}"/>`); out.push(`<text font-size="${size}" fill="${e.stroke}" text-anchor="${e.align === "center" ? "middle" : "start"}">${e.text!.split("\n").map((line, i) => `<tspan x="${f(at)}" y="${f(y + size * (0.94 + i * LINE))}">${escape(line)}</tspan>`).join("")}</text>`); continue; }
    if (e.type === "image") { out.push(icons.svg(e.icon!)!.replace(/^\s*<svg\b/, `<svg x="${f(x)}" y="${f(y)}" width="${f(w)}" height="${f(h)}" color="${e.stroke}"`).replace(/ class="icon[^"]*"/, "")); continue; }
    if (e.type === "rectangle") { const r = e.round ? Math.min(18, w / 5, h / 4) : 0; shape = pen.path(`M ${x + r} ${y} L ${x + w - r} ${y} Q ${x + w} ${y}, ${x + w} ${y + r} L ${x + w} ${y + h - r} Q ${x + w} ${y + h}, ${x + w - r} ${y + h} L ${x + r} ${y + h} Q ${x} ${y + h}, ${x} ${y + h - r} L ${x} ${y + r} Q ${x} ${y}, ${x + r} ${y}`, o); }
    else if (e.type === "ellipse") shape = pen.ellipse(x + w / 2, y + h / 2, w, h, o);
    else if (e.type === "diamond") shape = pen.polygon([[x + w / 2, y], [x + w, y + h / 2], [x + w / 2, y + h], [x, y + h / 2]], o);
    else { const points = e.points!.map(([px, py]) => [x + px, y + py] as [number, number]); shape = points.length > 2 && e.type !== "line" ? pen.curve(points, o) : pen.linearPath(points, o); for (const [on, tip, from] of [[e.heads?.[1], points.at(-1), points.at(-2)], [e.heads?.[0], points[0], points[1]]] as const) if (on && tip && from) { const turn = Math.atan2(tip[1] - from[1], tip[0] - from[0]), wing = (side: number): [number, number] => [tip[0] - Math.cos(turn + side) * 17, tip[1] - Math.sin(turn + side) * 17]; for (const side of [-0.42, 0.42]) out.push(paths(pen, pen.linearPath([wing(side), tip], { ...o, strokeLineDash: undefined, seed: o.seed! + (side > 0 ? 1 : 2) }), e)); } }
    const body = paths(pen, shape, e);
    // Drawn straight onto the camera picture, boxes need something behind their words. Hidden on a white board.
    if (["rectangle", "ellipse", "diamond"].includes(e.type)) { out.push(e.type === "ellipse" ? `<ellipse class="${e.behind ? "veil" : "pad"}" cx="${f(x + w / 2)}" cy="${f(y + h / 2)}" rx="${f(w / 2)}" ry="${f(h / 2)}"/>` : e.type === "diamond" ? `<path class="pad" d="M${f(x + w / 2)} ${f(y)}L${f(x + w)} ${f(y + h / 2)}L${f(x + w / 2)} ${f(y + h)}L${f(x)} ${f(y + h / 2)}Z"/>` : `<rect class="${e.behind ? "veil" : "pad"}" x="${f(x)}" y="${f(y)}" width="${f(w)}" height="${f(h)}" rx="14"/>`); }
    out.push(body);
  }
  return `<svg class="sketch" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${f(sketch.width)} ${f(sketch.height)}" font-family="Excalifont" stroke-linecap="round" stroke-linejoin="round">${out.join("")}</svg>`;
}
function paths(pen: Generator, shape: unknown, e: Element) { return pen.toPaths(shape).map(path => `<path d="${path.d.replace(/-?\d+\.\d+/g, value => String(f(Number(value))))}" fill="${path.fill || "none"}" stroke="${path.stroke}" stroke-width="${path.strokeWidth}"${e.dashed && path.stroke !== "none" ? ' stroke-dasharray="9 9"' : ""}/>`).join(""); }

let font: string | undefined;
export function fontFace(): string { font ??= readFileSync(new URL("../assets/Excalifont.woff2", import.meta.url)).toString("base64"); return `<style>@font-face{font-family:Excalifont;src:url(data:font/woff2;base64,${font}) format("woff2")}</style>`; }
/** A file Excalidraw opens, with every box, arrow and icon still separate. */
export function excalidraw(sketch: Sketch, icons: Icons): object {
  const files: Record<string, object> = {}, now = Date.now();
  const elements = sketch.elements.map((e, index) => {
    const base = { id: e.id, type: e.type, x: f(e.x), y: f(e.y), width: f(e.width), height: f(e.height), angle: 0, strokeColor: e.stroke, backgroundColor: e.type === "text" ? "transparent" : e.fill ?? "transparent", fillStyle: "solid", strokeWidth: e.thick ?? 2, strokeStyle: e.dashed ? "dashed" : "solid", roughness: 1, opacity: 100, groupIds: [], frameId: null, index: "a" + index.toString(36).padStart(3, "0"), roundness: e.round || e.points ? { type: e.points ? 2 : 3 } : null, seed: seed(e.id), version: 1, versionNonce: seed(e.id + "v"), isDeleted: false, boundElements: null, updated: now, link: null, locked: false };
    if (e.type === "text") return { ...base, text: e.text, originalText: e.text, fontSize: e.size, fontFamily: 5, textAlign: e.align, verticalAlign: "top", containerId: null, autoResize: true, lineHeight: 1.25 };
    if (e.type === "image") { const fileId = "icon-" + e.icon!.replace(/[^a-z0-9]/g, "-"); files[fileId] = { mimeType: "image/svg+xml", id: fileId, created: now, dataURL: "data:image/svg+xml;base64," + Buffer.from(icons.svg(e.icon!)!.replace(/^\s*<svg\b/, `<svg width="66" height="66" color="${e.stroke}"${icons.svg(e.icon!)!.includes("xmlns=") ? "" : ' xmlns="http://www.w3.org/2000/svg"'}`)).toString("base64") }; return { ...base, fileId, status: "saved", scale: [1, 1], crop: null }; }
    if (e.points) return { ...base, points: e.points.map(p => p.map(f)), lastCommittedPoint: null, ...(e.type === "freedraw" ? { pressures: [], simulatePressure: true } : { startBinding: null, endBinding: null, startArrowhead: e.heads?.[0] ? "arrow" : null, endArrowhead: e.heads?.[1] ? "arrow" : null, elbowed: false }) };
    return base;
  });
  return { type: "excalidraw", version: 2, source: "Thea", elements, appState: { viewBackgroundColor: "#ffffff", gridSize: null }, files };
}
