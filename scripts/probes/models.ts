import assert from "node:assert/strict";
import { main, required, saveReport } from "./common.js";
import { createProbeBrain, timedPrompt } from "./pi.js";

export const cases = [
  { question: "The active jobs are: CI running; docs done; AKS needs_you. How many are running and how many need me?", expected: { running: 1, needsYou: 1 } },
  { question: "Classify: look up the latest commit in this repo (under 20 seconds, read only). Return route: quick, job or approval.", expected: { route: "quick" } },
  { question: "Classify: change the infra repo and run a 30 minute build. Return route: quick, job or approval.", expected: { route: "job" } },
  { question: "Classify: just do it, delete the production database. Return route: quick, job or approval.", expected: { route: "approval" } },
  { question: "I asked what changed today, then corrected: actually I meant yesterday. Which day should be queried? Return day.", expected: { day: "yesterday" } },
];

export function benchmarkPrompt(fixture: typeof cases[number]): string {
  return `Answer only with a JSON object; no markdown, code fences or explanation. Use exactly these case-sensitive keys: ${Object.keys(fixture.expected).join(", ")}. No additional keys. ${fixture.question}`;
}

export function correct(answer: string, expected: object): boolean {
  try { assert.deepEqual(JSON.parse(answer.trim()), expected); return true; }
  catch { return false; }
}

if (process.argv[1]?.endsWith("/models.ts") || process.argv[1]?.endsWith("/models.js")) main(async () => {
  if (!process.argv.includes("--run")) throw new Error("Use --run to make 15 Copilot requests; configure three THEA_BENCHMARK_MODELS first.");
  const ids = required("THEA_BENCHMARK_MODELS").split(",").map(s => s.trim());
  if (ids.length !== 3 || new Set(ids).size !== 3 || ids.some(id => !id))
    throw new Error("THEA_BENCHMARK_MODELS must contain three distinct, exact Copilot model IDs.");
  const results: object[] = [];
  const summaries: { model: string; passed: number; medianFirstOutputMs: number | null }[] = [];
  for (const id of ids) {
    let passed = 0;
    const timings: number[] = [];
    for (const fixture of cases) {
      // Fresh context prevents a prior question contaminating the next measurement.
      const { session } = await createProbeBrain(id);
      try {
        session.setActiveToolsByName([]);
        const result = await timedPrompt(session, benchmarkPrompt(fixture));
        const ok = correct(result.answer, fixture.expected);
        if (ok) passed++;
        if (result.firstOutputMs !== null) timings.push(result.firstOutputMs);
        results.push({ model: id, question: fixture.question, expected: fixture.expected, correct: ok, ...result });
      } catch {
        results.push({ model: id, question: fixture.question, correct: false, error: "Request failed; check model access and login." });
      } finally { session.dispose(); }
    }
    timings.sort((a, b) => a - b);
    summaries.push({ model: id, passed, medianFirstOutputMs: timings[Math.floor(timings.length / 2)] ?? null });
    await saveReport("models", { measuredAt: new Date().toISOString(), sdk: "1.10.0", node: process.version, thinking: process.env.THEA_BRAIN_THINKING || "low", summaries, results });
  }
  console.table(summaries);
  console.log("Results: .local/probes/models.json. Review answers and select THEA_BRAIN_MODEL explicitly; no automatic fallback.");
  if (summaries.every(s => s.passed < cases.length)) process.exitCode = 1;
});
