import assert from "node:assert/strict";
import { test } from "node:test";
import { DEFAULT_STYLE } from "@thea/shared";
import { Store, Style } from "./index.js";
test("her look and banner are kept, shared and checked", () => {
  const store = new Store(":memory:"), style = new Style(store); let told = 0; style.changed = () => { told++; };
  try {
    assert.deepEqual(style.view(), DEFAULT_STYLE); style.update({ look: { color: "#2fd3c4" } }); style.update({ look: { head: 0.8 }, banner: { text: "  Recording \n notes ", shape: "pill" } }); assert.equal(told, 2);
    const again = new Style(store).view(); assert.deepEqual(again.look, { color: "#2FD3C4", head: 0.8 }); assert.equal(again.banner.text, "Recording notes"); assert.equal(again.banner.color, DEFAULT_STYLE.banner.color);
    style.update({ look: { head: 0.8 } }); assert.equal(told, 2, "no news when nothing changed");
    for (const bad of [{ look: { color: "red" } }, { look: { head: 5 } }, { look: { head: NaN } }, { look: { size: 1 } }, { look: [] }, { banner: { text: " " } }, { banner: { text: "x".repeat(121) } }, { banner: { shape: "star" } }, { banner: { size: 9 } }]) assert.throws(() => style.update(bad), JSON.stringify(bad));
    style.update({ look: null, banner: null }); assert.deepEqual(style.view(), DEFAULT_STYLE);
  } finally { store.close(); }
});
