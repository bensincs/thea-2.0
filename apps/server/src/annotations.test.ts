import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Store } from "@thea/db";
import { annotation, Annotations, clean, Icons } from "./annotations.js";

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
test("the switch is remembered, what was showing is not", () => {
  const store = new Store(":memory:"), icons = new Icons(), first = new Annotations(store, icons); let news = 0; first.changed = () => { news++; };
  try { assert.throws(() => first.show({ html: "Hi" }), /switched off/); first.turn(true); first.show({ html: "Hi" }); const again = new Annotations(store, icons); assert.deepEqual(again.view(), { on: true }); first.clear(); first.clear(); assert.deepEqual(first.view(), { on: true }); first.show({ html: "Hi" }); first.turn(false); assert.deepEqual(first.view(), { on: false }); assert.equal(news, 5); assert.throws(() => first.turn("yes")); } finally { store.close(); }
});
