import { createServer } from "node:http";
import { randomUUID } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";
import { endpoint, listen, main, positiveInt, readBody, reply, required, saveReport } from "./common.js";
import { verifySignature } from "./webhook.js";

main(async () => {
  const base = endpoint(required("THEA_VIKUNJA_URL"), "THEA_VIKUNJA_URL").toString().replace(/\/$/, "");
  const token = required("THEA_VIKUNJA_TOKEN");
  const project = positiveInt(required("THEA_VIKUNJA_PROJECT_ID"), "project");
  const view = positiveInt(required("THEA_VIKUNJA_VIEW_ID"), "view");
  async function api<T>(path: string, method = "GET", body?: object): Promise<T> {
    const res = await fetch(base + path, {
      method, headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) throw new Error(`Vikunja ${method} ${path} failed (HTTP ${res.status}).`);
    return await res.json() as T;
  }
  const info = await api<{ version?: string }>("/info");
  const buckets = await api<{ id: number; title: string }[]>(`/projects/${project}/views/${view}/buckets`);
  console.log(JSON.stringify({ version: info.version, buckets: buckets.map(b => ({ id: b.id, title: b.title })) }, null, 2));
  if (!process.argv.includes("--run")) {
    console.log("Read-only check complete. --run creates a probe task and signed webhook; --cleanup explicitly deletes only those artifacts.");
    return;
  }
  const ready = positiveInt(required("THEA_VIKUNJA_READY_BUCKET_ID"), "ready bucket");
  const running = positiveInt(required("THEA_VIKUNJA_RUNNING_BUCKET_ID"), "running bucket");
  if (ready === running || ![ready, running].every(id => buckets.some(b => b.id === id)))
    throw new Error("Configure two distinct buckets in the selected project view.");
  const secret = required("THEA_VIKUNJA_WEBHOOK_SECRET");
  const target = endpoint(required("THEA_VIKUNJA_WEBHOOK_TARGET"), "webhook target");
  if (target.pathname !== "/hooks/vikunja") throw new Error("Webhook target must end in /hooks/vikunja.");
  const marker = `Thea Phase 0 ${randomUUID()}`;
  const events = new Map<number, Set<string>>();
  const server = createServer((req, res) => {
    void (async () => {
      if (req.method !== "POST" || req.url !== "/hooks/vikunja") { reply(res, 404, "Not found"); return; }
      const raw = await readBody(req);
      const signature = req.headers["x-vikunja-signature"];
      if (!verifySignature(raw, typeof signature === "string" ? signature : undefined, secret)) {
        reply(res, 401, "Invalid signature"); return;
      }
      const event = JSON.parse(raw.toString()) as { event_name?: string; data?: { task?: { id?: number; title?: string } } };
      const task = event.data?.task;
      if (task?.title === marker && typeof task.id === "number" && typeof event.event_name === "string") {
        const seen = events.get(task.id) ?? new Set<string>();
        seen.add(event.event_name); events.set(task.id, seen);
      }
      reply(res, 200, "OK");
    })().catch(() => { if (!res.headersSent) reply(res, 400, "Invalid webhook"); });
  });
  const port = await listen(server, positiveInt(process.env.THEA_PROBE_PORT || "4310", "THEA_PROBE_PORT"));
  console.log(`Listening on 127.0.0.1:${port}; route the configured webhook URL here. No egress settings are changed by this probe.`);
  let webhookId: number | undefined;
  let taskId: number | undefined;
  let passed = false;
  try {
    const hook = await api<{ id: number }>(`/projects/${project}/webhooks`, "PUT", {
      target_url: target.toString(), secret, events: ["task.created", "task.updated"], is_enabled: true,
    });
    webhookId = positiveInt(String(hook.id), "created webhook ID");
    const task = await api<{ id: number }>(`/projects/${project}/tasks`, "PUT", { title: marker, description: "Disposable Phase 0 integration probe." });
    taskId = positiveInt(String(task.id), "created task ID");
    for (const bucket of [ready, running]) {
      await api(`/projects/${project}/views/${view}/buckets/${bucket}/tasks`, "POST", {
        task_id: taskId, bucket_id: bucket, project_view_id: view,
      });
      const readback = await api<{ buckets?: { id: number; project_view_id: number }[] }>(`/tasks/${taskId}?expand=buckets`);
      if (!readback.buckets?.some(b => b.id === bucket && b.project_view_id === view))
        throw new Error("Vikunja bucket move did not survive API readback.");
    }
    const deadline = Date.now() + 30_000;
    while (!events.get(taskId)?.has("task.created") && Date.now() < deadline) await sleep(200);
    if (!events.get(taskId)?.has("task.created"))
      throw new Error("No matching signed task.created webhook arrived. Check target reachability and Vikunja outgoing-request policy.");
    passed = true;
    console.log("PASS: task created, both bucket moves read back, signed task.created received.");
  } finally {
    const report = {
      cleanupCompleted: false,
      passed, version: info.version, project, view, taskId, webhookId,
      signedEvents: taskId ? [...(events.get(taskId) ?? [])] : [], cleanupRequested: process.argv.includes("--cleanup"),
    };
    await saveReport("vikunja", report);
    if (process.argv.includes("--cleanup")) {
      // Only IDs created by this invocation; never delete existing board contents.
      try {
        if (webhookId) await api(`/projects/${project}/webhooks/${webhookId}`, "DELETE");
        if (taskId) await api(`/tasks/${taskId}`, "DELETE");
        report.cleanupCompleted = true;
        await saveReport("vikunja", report);
      } finally { server.close(); server.closeAllConnections(); }
    } else {
      console.log("Probe artifacts retained. IDs: .local/probes/vikunja.json (the webhook will target a stopped receiver).");
      server.close(); server.closeAllConnections();
    }
  }
});
