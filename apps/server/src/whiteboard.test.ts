import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Store } from "@thea/db";
import { Icons, Whiteboard } from "./whiteboard.js";

test("icons, logos and local sets are found by name", async () => {
  const dir = await mkdtemp(join(tmpdir(), "thea-icons-")); await mkdir(join(dir, "azure")); await writeFile(join(dir, "azure/key-vaults.svg"), '<?xml version="1.0"?><svg width="18" height="18" viewBox="0 0 18 18"><title>x</title><path d="M1"/></svg>');
  try {
    const icons = new Icons(dir); assert.doesNotMatch(icons.svg("azure:key-vaults")!, /<title|<\?xml|width="18"/); assert.ok(icons.svg("rocket")); assert.ok(icons.svg("logo:docker-icon"));
    assert.equal(icons.find("key vault")[0], "azure:key-vaults"); assert.ok(icons.find("github").some(name => name.startsWith("logo:github"))); assert.equal(icons.svg("azure:../../secret"), undefined); assert.equal(icons.svg("constructor"), undefined);
  } finally { await rm(dir, { recursive: true, force: true }); }
});
test("the whiteboard is kept, and one switch shows it on camera", () => {
  const store = new Store(":memory:"), icons = new Icons(), board = new Whiteboard(store, icons), note = (text: string) => ({ lists: [{ items: [{ text }] }] }); let told = 0; board.changed = () => { told++; };
  try {
    assert.equal(board.view().on, false); assert.throws(() => board.file(), /empty/); assert.equal(board.put(note("First")).on, false, "writing does not switch it on"); board.turn(true); board.turn(true); assert.equal(told, 2);
    assert.equal(board.put(note("Second")).on, true); const again = new Whiteboard(store, icons); assert.equal(again.view().on, true, "the switch and the board survive a restart"); assert.match(again.view().content!.html, /Second/); assert.ok(again.file());
    board.turn(false); assert.match(board.describe(), /Second/, "off is not erased"); assert.throws(() => board.put({ html: "<h1>Web page</h1>" }), "only drawings go on it"); assert.match(board.describe(), /Second/, "a mistake leaves the board alone");
    board.turn(true); board.clear(); assert.match(board.describe(), /empty/); assert.equal(board.view().on, true, "wiping leaves the switch alone"); assert.equal(new Whiteboard(store, icons).view().content, undefined); assert.throws(() => board.turn("yes"));
    store.db.prepare("INSERT INTO settings(key,value) VALUES('whiteboard',?)").run(JSON.stringify({ kind: "html", input: { html: "<b>Old</b>" } })); assert.equal(new Whiteboard(store, icons).view().content, undefined, "an old web page is not shown");
  } finally { store.close(); }
});
test("lists, tables and charts are drawn by hand too, without overlaps", () => {
  const store = new Store(":memory:"), board = new Whiteboard(store, new Icons()); type Shape = { id: string; type: string; x: number; y: number; width: number; height: number };
  const drawn = (input: unknown) => { const html = board.put(input).content!.html; assert.match(html, /^<style>@font-face[\s\S]*<svg class="sketch"/); assert.doesNotMatch(html, /NaN|undefined/); const elements = (board.file() as { elements: Shape[] }).elements, text = elements.filter(e => e.type === "text"); for (const [i, a] of text.entries()) for (const b of text.slice(i + 1)) assert.ok(a.x + a.width <= b.x || b.x + b.width <= a.x || a.y + a.height <= b.y || b.y + b.height <= a.y, a.id + " over " + b.id); assert.equal(new Set(elements.map(e => e.id)).size, elements.length); return elements; };
  try {
    const agenda = drawn({ title: "Agenda", lists: [{ numbered: true, items: [{ text: "Budget", done: true }, { text: "A much longer item about hiring two more engineers before the summer", done: false }] }] }); assert.equal(agenda.filter(e => e.id.endsWith(":mark")).length, 2); assert.equal(agenda.filter(e => e.id.endsWith(":tick")).length, 1);
    drawn({ lists: [{ title: "Pros", items: ["Fast", "Cheap"] }, { title: "Cons", color: "red", items: ["Needs a new contract with the supplier"] }, { numbered: true, items: ["Ask", "Decide"] }] });
    const table = drawn({ title: "Plans", table: [["Plan", "Cost", "Users"], ["Basic", "£10", "5"], ["Pro with everything included", "£40"]] }); assert.ok(table.some(e => e.id === "table:2:1"));
    const chart = drawn({ bars: [{ label: "October", value: 40, shown: "£40k" }, { label: "November", value: 80 }, { label: "December", value: 0 }] }), bar = (i: number) => chart.find(e => e.id === "bar" + i)!; assert.ok(Math.abs(bar(1).height / bar(0).height - 2) < 0.01); assert.equal(Math.round(bar(0).y + bar(0).height), Math.round(bar(1).y + bar(1).height), "bars stand on one line");
    for (const bad of [{ lists: [{ items: [] }] }, { lists: [{ items: [{ text: "" }] }] }, { bars: [{ label: "A", value: -1 }] }, { bars: [{ label: "A" }] }, { table: ["x"] }, { table: [[]] }]) assert.throws(() => board.put(bad), JSON.stringify(bad));
  } finally { store.close(); }
});
test("a sketch is laid out without overlaps, keeps its wobble when changed, and opens in Excalidraw", () => {
  const store = new Store(":memory:"), board = new Whiteboard(store, new Icons());
  try {
    const input = { title: "Web <shop>", boxes: [{ id: "user", label: "Customer", shape: "circle" }, { id: "app", label: "Web app", icon: "rocket", group: "net" }, { id: "db", label: "A database with a rather long name", color: "blue", group: "net" }, { id: "ok", label: "Paid?", shape: "diamond" }], groups: [{ id: "net", label: "Network" }], arrows: [{ from: "user", to: "app", label: "buys" }, { from: "app", to: "db", dashed: true }, { from: "app", to: "ok", both: true }] }, made = board.put(input).content!;
    assert.match(made.html, /Excalifont/); assert.match(made.html, /Web &#60;shop&#62;/); assert.doesNotMatch(made.html, /NaN|undefined|<shop>/); assert.match(board.describe(), /"id":"db"/);
    const file = board.file() as { type: string; elements: { id: string; type: string; x: number; y: number; width: number; height: number; points?: number[][] }[]; files: Record<string, { dataURL: string }> }, box = (id: string) => file.elements.find(e => e.id === id)!; assert.equal(file.type, "excalidraw"); assert.deepEqual(new Set(file.elements.map(e => e.type)), new Set(["text", "rectangle", "ellipse", "diamond", "arrow", "image"])); assert.match(Object.values(file.files)[0]!.dataURL, /^data:image\/svg/);
    const apart = (a: string, b: string) => box(a).x + box(a).width <= box(b).x || box(b).x + box(b).width <= box(a).x || box(a).y + box(a).height <= box(b).y || box(b).y + box(b).height <= box(a).y; for (const [a, b] of [["user", "db"], ["user", "ok"], ["db", "ok"], ["title", "user"], ["title", "group:net"]] as const) assert.ok(apart(a, b), a + " and " + b);
    const first = made.html.match(/<path d="[^"]+"/)![0]; assert.equal(board.put(input).content!.html, made.html, "drawn the same way every time"); assert.ok(first.length > 20);
    assert.match(board.put({ drawing: [{ type: "rectangle", x: 100, y: 200, width: 300, height: 200, text: "House", fill: true, color: "yellow" }, { type: "line", x: 100, y: 200, points: [[0, 0], [150, -120], [300, 0]] }, { type: "icon", x: 500, y: 100, icon: "sun" }] }).content!.html, /House/);
    for (const bad of [{}, { boxes: [{ id: "a", label: "A" }], arrows: [{ from: "a", to: "zzz" }] }, { boxes: [{ id: "a", label: "A" }, { id: "a", label: "B" }] }, { boxes: [{ id: "a", label: "A", icon: "no-such-icon-x" }] }, { drawing: [{ type: "video", x: 0, y: 0 }] }, { drawing: [{ type: "line", x: 0, y: 0, points: [[0, 0]] }] }, { boxes: Array.from({ length: 25 }, (_, i) => ({ id: "b" + i, label: "B" })) }]) assert.throws(() => board.put(bad), JSON.stringify(bad).slice(0, 70));
  } finally { store.close(); }
});
