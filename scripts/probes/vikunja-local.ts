import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdir, mkdtemp, writeFile, rm } from "node:fs/promises";
import { resolve, join } from "node:path";
import { randomBytes } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";
import { main } from "./common.js";

main(async () => {
  if (!process.argv.includes("--run")) throw new Error("--run starts a disposable loopback-only Vikunja instance and creates test data.");
  await mkdir(".local/probes", { recursive: true });
  const dir = await mkdtemp(resolve(".local/probes/vikunja-fixture-"));
  const config = join(dir, "config.yml");
  const port = 4346;
  const callbackPort = 4347;
  await writeFile(config, JSON.stringify({
    service: { interface: `127.0.0.1:${port}`, publicurl: `http://127.0.0.1:${port}/`, rootpath: dir, secret: randomBytes(32).toString("hex"), enableregistration: true },
    database: { type: "sqlite", path: join(dir, "vikunja.db") },
    files: { basepath: join(dir, "files") },
    cors: { enable: false }, sentry: { enabled: false, frontendenabled: false },
    // Only this disposable, unauthenticated-data-free fixture may call loopback.
    // Never set this on an existing or multi-user Vikunja service.
    outgoingrequests: { allownonroutableips: true },
  }), { mode: 0o600 });
  const server = spawn(resolve(".local/tools/vikunja"), ["--config", config, "web"], { cwd: dir, stdio: "ignore" });
  let exited = false;
  server.once("exit", () => { exited = true; });
  const stopped = once(server, "exit");
  let token = "";
  const base = `http://127.0.0.1:${port}/api/v1`;
  async function api<T>(path: string, method = "GET", body?: object): Promise<T> {
    const response = await fetch(base + path, { method, headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(5000) });
    if (!response.ok) throw new Error(`Fixture ${method} ${path} failed (HTTP ${response.status}).`);
    return await response.json() as T;
  }
  try {
    let ready = false;
    for (let i = 0; i < 80; i++) {
      if (exited) throw new Error("Disposable Vikunja exited during startup.");
      try { await api("/info"); ready = true; break; } catch { await sleep(250); }
    }
    if (!ready) throw new Error("Disposable Vikunja did not become ready.");
    const password = randomBytes(24).toString("hex");
    await api("/register", "POST", { username: "thea-probe", email: "thea-probe@example.invalid", password });
    const login = await api<{ token: string }>("/login", "POST", { username: "thea-probe", password });
    token = login.token;
    if (!token) throw new Error("Fixture login returned no token.");
    const project = await api<{ id: number }>("/projects", "PUT", { title: "Thea disposable Phase 0 board" });
    const view = await api<{ id: number }>(`/projects/${project.id}/views`, "PUT", { title: "Thea board", view_kind: "kanban", bucket_configuration_mode: "manual" });
    const existing = await api<{ id: number; title: string }[]>(`/projects/${project.id}/views/${view.id}/buckets`);
    const buckets: number[] = [];
    for (const [index, title] of ["Ready", "Running", "Needs you", "Done"].entries()) {
      const previous = existing[index];
      const bucket = previous
        ? await api<{ id: number }>(`/projects/${project.id}/views/${view.id}/buckets/${previous.id}`, "POST", { ...previous, title })
        : await api<{ id: number }>(`/projects/${project.id}/views/${view.id}/buckets`, "PUT", { title });
      buckets.push(bucket.id);
    }
    const routes = await api<Record<string, Record<string, unknown>>>("/routes");
    const permissions: Record<string, string[]> = {};
    // Inspect the API's actual permission names. The token grants only groups
    // needed for probe tasks, buckets and webhooks, never user/token administration.
    for (const [group, methods] of Object.entries(routes)) {
      if (/^(tasks|projects|projects_views|projects_views_tasks|projects_webhooks)$/.test(group)) permissions[group] = Object.keys(methods);
    }
    console.log("Probe permission groups:", Object.keys(permissions).join(", "));
    const limited = await api<{ token: string }>("/tokens", "PUT", { title: "Thea short-lived probe", expires_at: new Date(Date.now() + 600_000).toISOString(), permissions });
    if (!limited.token) throw new Error("Fixture API token was not issued.");
    console.log("Disposable Vikunja running on loopback; invoking the real API/webhook probe with a limited, ten-minute token.");
    const child = spawn(process.execPath, ["--import", import.meta.resolve("tsx"), resolve("scripts/probes/vikunja.ts"), "--run", "--cleanup"], {
      stdio: "inherit",
      env: { ...process.env, THEA_VIKUNJA_URL: base, THEA_VIKUNJA_TOKEN: limited.token, THEA_VIKUNJA_PROJECT_ID: String(project.id), THEA_VIKUNJA_VIEW_ID: String(view.id), THEA_VIKUNJA_READY_BUCKET_ID: String(buckets[0]), THEA_VIKUNJA_RUNNING_BUCKET_ID: String(buckets[1]), THEA_VIKUNJA_WEBHOOK_SECRET: randomBytes(32).toString("hex"), THEA_VIKUNJA_WEBHOOK_TARGET: `http://127.0.0.1:${callbackPort}/hooks/vikunja`, THEA_PROBE_PORT: String(callbackPort) },
    });
    const timer = setTimeout(() => child.kill("SIGTERM"), 60_000);
    const [code] = await once(child, "exit");
    clearTimeout(timer);
    if (code !== 0) throw new Error("Live Vikunja probe failed.");
  } finally {
    if (!exited) server.kill("SIGTERM");
    const force = setTimeout(() => server.kill("SIGKILL"), 2000);
    await stopped;
    clearTimeout(force);
    await rm(dir, { recursive: true, force: true });
    console.log("Disposable Vikunja stopped; its database, config and credentials removed.");
  }
});
