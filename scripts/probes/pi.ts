import {
  createAgentSession, DefaultResourceLoader, getAgentDir, ModelRuntime, SessionManager,
  type ExtensionFactory,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { required } from "./common.js";
import { findModel, usualProvider } from "../../packages/brain/src/models.js";

export function thinking(name: string) {
  const level = process.env[name] || "low";
  if (!["off", "minimal", "low", "medium", "high", "xhigh", "max"].includes(level))
    throw new Error(`Invalid ${name}.`);
  return level as "off" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max";
}

export async function piRuntime() {
  const runtime = await ModelRuntime.create();
  const available = await runtime.getAvailable();
  if (!available.length) throw new Error("Pi is not signed in to anything. Run pi auth login as this user.");
  return { runtime, available };
}

export async function createProbeBrain(modelId = required("THEA_BRAIN_MODEL")) {
  const { runtime, available } = await piRuntime();
  const model = findModel(modelId, available, usualProvider(process.cwd()));
  if (!model) throw new Error(`Model ${modelId} unavailable. Available: ${available.map(m => m.id).join(", ")}`);
  const cwd = process.cwd();
  const agentDir = getAgentDir();
  let resources: { instructions: string[]; skills: string[]; extensions: string[] };
  const extension: ExtensionFactory = pi => {
    pi.registerTool({
      name: "describe_runtime", label: "Describe runtime",
      description: "List the instruction files, skills and extensions discovered by this probe.",
      parameters: Type.Object({}),
      async execute() {
        return { content: [{ type: "text", text: JSON.stringify(resources) }], details: {} };
      },
    });
  };
  const loader = new DefaultResourceLoader({
    cwd, agentDir, noExtensions: true, extensionFactories: [extension],
  });
  await loader.reload();
  const loaded = loader.getExtensions();
  if (loaded.errors.length) throw new Error("Pi extension loading failed.");
  resources = {
    instructions: loader.getAgentsFiles().agentsFiles.map(f => f.path),
    skills: loader.getSkills().skills.map(s => s.name),
    extensions: loaded.extensions.map(e => e.path),
  };
  const { session } = await createAgentSession({
    cwd, agentDir, resourceLoader: loader, modelRuntime: runtime, model,
    thinkingLevel: thinking("THEA_BRAIN_THINKING"),
    sessionManager: SessionManager.inMemory(), tools: ["describe_runtime"],
  });
  if (!session.getActiveToolNames().includes("describe_runtime")) {
    session.dispose();
    throw new Error("Inline probe tool did not load.");
  }
  return { session, resources, model };
}

export async function timedPrompt(session: Awaited<ReturnType<typeof createProbeBrain>>["session"], prompt: string, timeoutMs = 60_000) {
  const start = performance.now();
  let firstOutputMs: number | null = null;
  let timedOut = false;
  const unsubscribe = session.subscribe(event => {
    if (event.type === "message_update" && event.assistantMessageEvent.type === "text_delta" && firstOutputMs === null)
      firstOutputMs = performance.now() - start;
  });
  const timer = setTimeout(() => { timedOut = true; void session.abort(); }, timeoutMs);
  try {
    await session.prompt(prompt);
    if (timedOut) throw new Error("Pi request timed out.");
    const answer = session.getLastAssistantText();
    if (!answer?.trim()) throw new Error("Pi returned no answer. Check its sign-in and model availability.");
    return { answer, firstOutputMs, totalMs: performance.now() - start };
  } finally { clearTimeout(timer); unsubscribe(); }
}
