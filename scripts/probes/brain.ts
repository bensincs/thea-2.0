import { main, saveReport } from "./common.js";
import { copilotRuntime, createProbeBrain, timedPrompt } from "./pi.js";

main(async () => {
  if (process.argv.includes("--list")) {
    const { available } = await copilotRuntime();
    console.log(available.map(m => m.id).join("\n"));
    return;
  }
  const { session, resources, model } = await createProbeBrain();
  let runtimeToolCalls = 0;
  const unsubscribe = session.subscribe(event => {
    if (event.type === "tool_execution_end" && event.toolName === "describe_runtime" && !event.isError) runtimeToolCalls++;
  });
  try {
    const answer = process.argv.includes("--ask")
      ? await timedPrompt(session, "Call describe_runtime and report exactly which instruction files, skills and extensions it lists. Do not read any other files.")
      : null;
    if (answer && runtimeToolCalls === 0) throw new Error("Brain answered without executing describe_runtime; the probe has not passed.");
    const report = {
      node: process.version, sdk: "1.10.0", model: model.id, resources,
      activeTools: session.getActiveToolNames(),
      runtimeToolCalls, answer,
    };
    console.log(JSON.stringify(report, null, 2));
    console.log("Saved:", await saveReport("brain", report));
  } finally { unsubscribe(); session.dispose(); }
});
