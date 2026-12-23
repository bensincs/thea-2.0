// Builds the server's Tailscale helper. Without Go, Thea still runs; she is then only reachable on this computer.
import { spawnSync } from "node:child_process";
const run = args => spawnSync("go", args, { cwd: import.meta.dirname, stdio: "inherit", env: { ...process.env, CGO_ENABLED: "0" } });
if (spawnSync("go", ["version"], { stdio: "ignore" }).status !== 0) { console.warn("Go is not installed, so built-in Tailscale was left out. See README.md."); process.exit(0); }
const result = process.argv.includes("--vet") ? run(["vet", "./node", "./tunnel"]) : run(["build", "-trimpath", "-ldflags=-s -w", "-o", "dist/thea-tunnel", "./tunnel"]);
process.exit(result.status ?? 1);
