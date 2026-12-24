import { test } from "node:test"; import assert from "node:assert/strict"; import { findModel } from "./models.js";
test("a model is found by its full name, and a bare one only when it is clear whose it is", () => {
  const list = [{ provider: "copilot", id: "opus" }, { provider: "anthropic", id: "opus" }, { provider: "openrouter", id: "google/gemini" }, { provider: "openai", id: "gpt" }];
  assert.equal(findModel("anthropic/opus", list)?.provider, "anthropic"); assert.equal(findModel("openrouter/google/gemini", list)?.id, "google/gemini"); assert.equal(findModel("gpt", list)?.provider, "openai");
  assert.equal(findModel("opus", list), undefined, "never guess whose account pays"); assert.equal(findModel("opus", list, "copilot")?.provider, "copilot"); assert.equal(findModel("nothing", list), undefined);
});
