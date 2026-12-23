import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Store } from "@thea/db";
import { annotation, clean, Icons, Whiteboard } from "./whiteboard.js";

test("nothing in an annotation can run or load from elsewhere", () => {
  const nasty = `<!doctype html><html><head><meta http-equiv=refresh content="0;url=//x"><link rel=stylesheet href=//evil.test/a.css><style>@import url(//evil.test/b.css);p{background:url('https://evil.test/c.png');color:red}</style></head><body onload="x()"><script>steal()</script><script src=//evil.test></script><p onclick='a' style="background:url(//evil.test/d)">Hi</p><img src="https://evil.test/e.png" onerror=y()><img src=//evil.test/f><img src="data:image/png;base64,AAAA"><a href="javascript:z()">go</a><svg><use href="#ok"/><image href="http://evil.test/g"/><script>q()</script></svg><iframe src="file:///etc/passwd"></iframe><form action=/x><input></form></body></html>`, safe = clean(nasty);
  assert.doesNotMatch(safe, /evil|script|onload|onclick|onerror|javascript|iframe|file:|<form|<input|<meta|<link|import/i); for (const kept of ["Hi", "color:red", "data:image/png", 'href="#ok"']) assert.ok(safe.includes(kept), kept);
});
test("icons, logos and local sets are drawn in, unknown ones are explained, and countdowns get an end", async () => {
  const dir = await mkdtemp(join(tmpdir(), "thea-icons-")); await mkdir(join(dir, "azure")); await writeFile(join(dir, "azure/key-vaults.svg"), '<?xml version="1.0"?><svg width="18" height="18" viewBox="0 0 18 18"><title>x</title><path d="M1"/></svg>');
  try {
    const icons = new Icons(dir), made = annotation({ html: '<i class="huge" data-icon="rocket"></i><i data-icon="logo:docker-icon"></i><i data-icon="azure:key-vaults"></i><b data-countdown="60"></b>', width: "large" }, icons, 1000);
    assert.equal(made.html.match(/<svg/g)!.length, 3); assert.match(made.html, /class="icon huge"/); assert.doesNotMatch(made.html, /<title|<\?xml|data-icon|width="18"/); assert.match(made.html, /data-ends="61000"/); assert.equal(made.ends, 61000); assert.equal(made.width, "large");
    assert.throws(() => annotation({ html: '<i data-icon="azure:key-vault"></i>' }, icons), /no icon called azure:key-vault \(try azure:key-vaults/); assert.equal(icons.find("key vault")[0], "azure:key-vaults"); assert.ok(icons.find("github").some(name => name.startsWith("logo:github"))); assert.equal(icons.svg("azure:../../secret"), undefined); assert.equal(icons.svg("constructor"), undefined);
    for (const bad of [{}, { html: " " }, { html: "<div></div>" }, { html: "<script>x</script>" }, { html: "x".repeat(40_001) }, { html: "x", width: "huge" }]) assert.throws(() => annotation(bad, icons), JSON.stringify(bad).slice(0, 60));
  } finally { await rm(dir, { recursive: true, force: true }); }
});
test("the whiteboard works any time and is kept, but reaches the camera only in a meeting and only when asked there", () => {
  const store = new Store(":memory:"), icons = new Icons(); let meeting = false; const make = () => { const board = new Whiteboard(store, icons); board.meeting = () => meeting; return board; }, board = make();
  try {
    board.turn(true); assert.equal(board.put("html", { html: "<p>Private</p>" }).live, false, "written outside a meeting stays private"); assert.throws(() => board.present(true), /Meeting mode/);
    meeting = true; assert.equal(board.view().live, false, "and does not appear when a meeting starts"); assert.equal(board.present(true).live, true); assert.equal(board.present(false).live, false); assert.ok(board.view().content, "hiding is not erasing");
    assert.equal(board.put("sketch", { boxes: [{ id: "a", label: "Shared" }] }).live, true, "asked for in the meeting, so shown there"); board.meetingEnded(); meeting = false; assert.equal(board.view().live, false); assert.match(board.describe(), /Shared/); meeting = true; assert.equal(board.view().live, false, "nor in the next one");
    const again = make(); assert.equal(again.view().on, true); assert.match(again.view().content!.html, /Shared/, "still there after a restart"); assert.ok(again.file());
    board.turn(false); assert.equal(board.put("html", { html: "Hi" }).live, false); assert.throws(() => board.present(true), /switched off/); assert.throws(() => board.file(), /no sketch/); assert.throws(() => board.put("html", { html: "" })); assert.match(board.describe(), /Hi/, "a mistake leaves the board alone");
    board.clear(); assert.match(board.describe(), /empty/); assert.equal(make().view().content, undefined); assert.throws(() => board.turn("yes"));
  } finally { store.close(); }
});
test("a sketch is laid out without overlaps, keeps its wobble when changed, and opens in Excalidraw", () => {
  const store = new Store(":memory:"), board = new Whiteboard(store, new Icons());
  try {
    const input = { title: "Web <shop>", boxes: [{ id: "user", label: "Customer", shape: "circle" }, { id: "app", label: "Web app", icon: "rocket", group: "net" }, { id: "db", label: "A database with a rather long name", color: "blue", group: "net" }, { id: "ok", label: "Paid?", shape: "diamond" }], groups: [{ id: "net", label: "Network" }], arrows: [{ from: "user", to: "app", label: "buys" }, { from: "app", to: "db", dashed: true }, { from: "app", to: "ok", both: true }] }, made = board.put("sketch", input).content!;
    assert.equal(made.paper, true); assert.match(made.html, /Excalifont/); assert.match(made.html, /Web &#60;shop&#62;/); assert.doesNotMatch(made.html, /NaN|undefined|<shop>/); assert.match(board.describe(), /"id":"db"/);
    const file = board.file() as { type: string; elements: { id: string; type: string; x: number; y: number; width: number; height: number; points?: number[][] }[]; files: Record<string, { dataURL: string }> }, box = (id: string) => file.elements.find(e => e.id === id)!; assert.equal(file.type, "excalidraw"); assert.deepEqual(new Set(file.elements.map(e => e.type)), new Set(["text", "rectangle", "ellipse", "diamond", "arrow", "image"])); assert.match(Object.values(file.files)[0]!.dataURL, /^data:image\/svg/);
    const apart = (a: string, b: string) => box(a).x + box(a).width <= box(b).x || box(b).x + box(b).width <= box(a).x || box(a).y + box(a).height <= box(b).y || box(b).y + box(b).height <= box(a).y; for (const [a, b] of [["user", "db"], ["user", "ok"], ["db", "ok"], ["title", "user"], ["title", "group:net"]] as const) assert.ok(apart(a, b), a + " and " + b);
    const first = made.html.match(/<path d="[^"]+"/)![0]; assert.equal(board.put("sketch", input).content!.html, made.html, "drawn the same way every time"); assert.ok(first.length > 20);
    assert.match(board.put("sketch", { drawing: [{ type: "rectangle", x: 100, y: 200, width: 300, height: 200, text: "House", fill: true, color: "yellow" }, { type: "line", x: 100, y: 200, points: [[0, 0], [150, -120], [300, 0]] }, { type: "icon", x: 500, y: 100, icon: "sun" }] }).content!.html, /House/);
    for (const bad of [{}, { boxes: [{ id: "a", label: "A" }], arrows: [{ from: "a", to: "zzz" }] }, { boxes: [{ id: "a", label: "A" }, { id: "a", label: "B" }] }, { boxes: [{ id: "a", label: "A", icon: "no-such-icon-x" }] }, { drawing: [{ type: "video", x: 0, y: 0 }] }, { drawing: [{ type: "line", x: 0, y: 0, points: [[0, 0]] }] }, { boxes: Array.from({ length: 25 }, (_, i) => ({ id: "b" + i, label: "B" })) }]) assert.throws(() => board.put("sketch", bad), JSON.stringify(bad).slice(0, 70));
  } finally { store.close(); }
});
