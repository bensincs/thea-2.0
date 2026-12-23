import { execFile, spawn } from "node:child_process";
import { promisify } from "node:util";
import { randomUUID } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";
import { main, required, saveReport } from "./common.js";
import { thinking } from "./pi.js";
import { workerIds, rexEventSummary } from "./rex-output.js";

const exec = promisify(execFile);
async function rex(...args: string[]) {
  const { stdout } = await exec("rex", ["--autostart=false", ...args], { timeout: 15_000, maxBuffer: 1024 * 1024 });
  return stdout;
}

main(async () => {
  const version = await rex("version");
  console.log(version.trim());
  const identity = JSON.parse(await rex("whoami", "--json")) as { session_id?: string; block_id?: string };
  console.log(JSON.stringify({ sessionId: identity.session_id, blockId: identity.block_id }));
  if (!process.argv.includes("--run")) {
    console.log("Read-only check. --run starts and prompts a new tool-free interactive Pi worker; --close also ends that new session.");
    return;
  }
  const model = required("THEA_WORKER_MODEL");
  const piExecutable = (await exec("which", ["pi"])).stdout.trim();
  const created = JSON.parse(await rex(
    "new", `thea-probe-${randomUUID().slice(0, 8)}`, "--cwd", process.cwd(), "--keep-open", "--shell=none", "--env", "PATH", "--json", "--",
    piExecutable, "--provider", "github-copilot", "--model", model, "--thinking", thinking("THEA_WORKER_THINKING"),
    "--no-extensions", "--no-mcp", "--no-tools", "--no-session",
  ));
  const { sessionId, blockId } = workerIds(created, identity.block_id);
  const eventTypes = new Map<string, number>();
  const programStates = new Set<string>();
  let pending = "";
  const follow = spawn("rex", ["--autostart=false", "events", "-s", sessionId, "--json"], { stdio: ["ignore", "pipe", "ignore"] });
  follow.on("error", () => { eventTypes.set("event_stream_error", 1); });
  follow.stdout.on("data", chunk => {
    pending += chunk.toString();
    if (pending.length > 1024 * 1024) { pending = ""; eventTypes.set("oversized_event", 1); }
    const lines = pending.split("\n"); pending = lines.pop() ?? "";
    for (const line of lines) try {
      const { type, programState } = rexEventSummary(JSON.parse(line));
      eventTypes.set(type, (eventTypes.get(type) ?? 0) + 1);
      if (programState) programStates.add(programState);
    } catch { /* ignore partial or non-JSON lines */ }
  });
  const marker = "THEA_" + randomUUID().replaceAll("-", "");
  let replied = false;
  try {
    // Look up live full IDs again before sending input; never touch another pane.
    await rex("session", "inspect", sessionId, "--json");
    await sleep(2500);
    await rex("send", "-s", sessionId, "-b", blockId, "--submit", `Reply with only the following string reversed, without spaces: ${marker.split("").reverse().join("")}`);
    const deadline = Date.now() + 60_000;
    while (Date.now() < deadline) {
      const screen = await rex("capture", "-s", sessionId, "-b", blockId, "--trim");
      if (screen.includes(marker)) { replied = true; break; }
      await sleep(1000);
    }
    if (!replied) throw new Error("Worker response not observed in 60 seconds; inspect the retained probe session.");
    console.log("PASS: Node created an interactive Pi session and observed its response.");
  } finally {
    follow.kill("SIGTERM");
    const report = {
      cleanupRequested: process.argv.includes("--close"), sessionClosed: false,
      version: version.trim(), sessionId, blockId, model, replied,
      events: Object.fromEntries(eventTypes), programStates: [...programStates],
      note: "No extensions loaded. Program status is native to this Pi version, but is not proof of job completion; finish_job is still required.",
    };
    await saveReport("rex", report);
    console.log(`Probe session: ${sessionId}; block: ${blockId}`);
    if (process.argv.includes("--close")) {
      await rex("session", "inspect", sessionId, "--json");
      const wait = rex("wait", blockId, "-s", sessionId, "--for", "10s", "--json").catch(() => "Worker terminated; Rex child-exit status unavailable.");
      await rex("kill", sessionId);
      console.log(await wait);
      const remaining = JSON.parse(await rex("ls", "--json")) as { sessions: { session_id: string }[] };
      report.sessionClosed = !remaining.sessions.some(s => s.session_id === sessionId);
      await saveReport("rex", report);
      if (!report.sessionClosed) throw new Error("The disposable Rex session is still present.");
    } else console.log("Retained for inspection. Use its full session ID when closing it.");
  }
});
