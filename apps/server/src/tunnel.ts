import { spawn, type ChildProcess } from "node:child_process";
import { existsSync } from "node:fs";
import { createInterface } from "node:readline";

export interface TunnelStatus { state: "off" | "starting" | "signin" | "approval" | "https" | "running" | "stopped"; url?: string; address?: string; account?: string; message?: string }
export interface TunnelOptions { binary: string; dir: string; name: string; key?: string }
const STATES = ["starting", "signin", "approval", "https", "running", "stopped"];
/** Runs the helper that puts this server on a Tailscale network as its own machine. */
export class Tunnel {
  private child?: ChildProcess; private retry?: ReturnType<typeof setTimeout>; private closed = false; private failures = 0; private now: TunnelStatus = { state: "off" };
  constructor(private options: TunnelOptions, private log: (event: string) => void = () => {}) {}
  /** The sign-in link decides whose network Thea joins, so it is never part of public health. */
  status(): TunnelStatus { return this.now; }
  health() { return { state: this.now.state, address: this.now.address }; }
  notice(): string | undefined {
    if (this.now.state === "signin" && this.now.url) return "Tailscale: open " + this.now.url + " to put Thea on your network";
    if (this.now.state === "approval") return "Tailscale: approve this machine in the admin console";
    if (this.now.message) return "Tailscale: " + this.now.message;
    return this.now.state === "running" ? "Tailscale: https://" + this.now.address : undefined;
  }
  start(port: number) {
    if (this.closed) return;
    if (!existsSync(this.options.binary)) { this.now = { state: "off", message: "Built-in Tailscale is missing. Install Go and build again." }; return; }
    const { PATH, HOME, TMPDIR, HTTPS_PROXY, NO_PROXY } = process.env;
    const child = spawn(this.options.binary, ["-dir", this.options.dir, "-name", this.options.name, "-target", "http://127.0.0.1:" + port], { stdio: ["pipe", "pipe", "ignore"], env: { PATH, HOME, TMPDIR, HTTPS_PROXY, NO_PROXY, TS_LOGS_DIR: this.options.dir, ...(this.options.key ? { THEA_TAILSCALE_AUTHKEY: this.options.key } : {}) } });
    this.child = child; this.now = { state: "starting" };
    createInterface({ input: child.stdout! }).on("line", line => {
      try { const next = JSON.parse(line) as TunnelStatus; if (!STATES.includes(next.state)) return; if (next.state !== this.now.state) this.log("tailscale_" + next.state); if (next.state === "running") this.failures = 0; this.now = next; } catch { /* Only status lines matter. */ }
    });
    child.once("error", () => {}); child.stdin!.on("error", () => {});
    child.once("close", () => {
      if (this.closed || this.child !== child) return;
      this.now = { state: "stopped", message: this.now.message || "Stopped unexpectedly; trying again." }; this.log("tailscale_stopped");
      this.retry = setTimeout(() => this.start(port), Math.min(60_000, 2000 * 2 ** Math.min(this.failures++, 5))); this.retry.unref();
    });
  }
  async close() {
    this.closed = true; clearTimeout(this.retry); const child = this.child; if (!child || child.exitCode !== null || child.signalCode || !child.pid) return;
    await new Promise<void>(yes => { const force = setTimeout(() => child.kill("SIGKILL"), 3000); child.once("close", () => { clearTimeout(force); yes(); }); child.stdin!.end(); });
  }
}
