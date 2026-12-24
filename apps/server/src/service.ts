import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import { run } from "./checks.js";

/** Another name lets a second Thea run beside the first. */
export const service = process.env.THEA_SERVICE || "thea";
const MARK = "# Made by Thea's installer. Changes here are lost when she updates.";
const folder = () => join(process.env.XDG_CONFIG_HOME || join(homedir(), ".config"), "systemd/user");
const quote = (value: string) => `"${value.replace(/[\\"]/g, "\\$&").replace(/%/g, "%%")}"`;
/** The owner's own tools, so she can use what they can. Folders that vanish with a terminal are left out. */
export const usefulPath = (path: string) => [...new Set(path.split(delimiter).filter(dir => dir.startsWith("/") && !dir.startsWith("/run/") && !dir.startsWith("/tmp/") && existsSync(dir)))].join(delimiter);

export function units(dir: string, path: string): Record<string, string> {
  const now = join(dir, "current"), common = `WorkingDirectory=${dir.replace(/%/g, "%%")}\nUMask=0077\nRestart=always\nRestartSec=3\n`;
  return {
    [service + ".service"]: `${MARK}\n[Unit]\nDescription=Thea\nWants=${service}-board.service\nAfter=${service}-board.service\nStartLimitIntervalSec=0\n\n[Service]\nExecStart=${quote(join(now, "node/bin/node"))} ${quote(join(now, "apps/server/dist/index.js"))}\nEnvironment=${quote("THEA_HOME=" + dir)}\nEnvironment=${quote("THEA_PI=" + join(now, "bin/pi"))}\nEnvironment=${quote("THEA_SERVICE=" + service)}\nEnvironment=${quote("PATH=" + path)}\n${common}TimeoutStopSec=30\n\n[Install]\nWantedBy=default.target\n`,
    [service + "-board.service"]: `${MARK}\n[Unit]\nDescription=Thea's job board (Vikunja)\nStartLimitIntervalSec=0\n\n[Service]\nExecStart=${quote(join(now, "tools/vikunja"))} --config ${quote(join(dir, ".local/vikunja/config.yml"))} web\n${common}\n[Install]\nWantedBy=default.target\n`,
  };
}
/** Refuses to touch a service of the same name that belongs to something else. */
export function foreign(): string | undefined {
  for (const name of [service + ".service", service + "-board.service"]) { const file = join(folder(), name); if (existsSync(file) && !readFileSync(file, "utf8").startsWith(MARK)) return file; }
  return undefined;
}
export const installed = () => existsSync(join(folder(), service + ".service")) && !foreign();
export async function systemctl(...args: string[]) { return run("systemctl", "--user", ...args); }
async function must(...args: string[]) { if (!(await systemctl(...args)).ok) throw new Error(`systemctl --user ${args.join(" ")} failed. Look at: thea logs`); }
export async function writeUnits(dir: string) {
  const other = foreign(); if (other) throw new Error(`${other} belongs to something else. Remove it first, or set THEA_SERVICE to another name.`);
  const kept = existsSync(join(folder(), service + ".service")) ? readFileSync(join(folder(), service + ".service"), "utf8").match(/^Environment="PATH=(.*)"$/m)?.[1] : undefined;
  mkdirSync(folder(), { recursive: true });
  // An update may run from a bare environment, so it keeps the path that setup recorded.
  for (const [name, text] of Object.entries(units(dir, kept && process.env.THEA_KEEP_PATH ? kept.replace(/%%/g, "%") : usefulPath(process.env.PATH || "/usr/bin:/bin")))) writeFileSync(join(folder(), name), text);
  await must("daemon-reload");
}
export async function start() { await must("enable", "--now", service + "-board.service", service + ".service"); }
export async function restart() { await must("restart", service + "-board.service", service + ".service"); }
export async function stop() { await must("stop", service + ".service", service + "-board.service"); }
export async function removeUnits() {
  if (foreign()) return;
  await systemctl("disable", "--now", service + ".service", service + "-board.service");
  for (const name of [service + ".service", service + "-board.service"]) rmSync(join(folder(), name), { force: true });
  await systemctl("daemon-reload");
}
export function inside() { try { return readFileSync("/proc/self/cgroup", "utf8").includes(`/${service}.service`); } catch { return false; } }
