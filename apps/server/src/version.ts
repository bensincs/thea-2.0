import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { repo } from "./config.js";

export interface Release { version: string; commit?: string; downloads?: string }
/** One version for the whole server, kept in the root package.json. Installed copies also know where they came from. */
export const release: Release = {
  version: String(JSON.parse(readFileSync(join(repo, "package.json"), "utf8")).version),
  ...(existsSync(join(repo, "release.json")) ? JSON.parse(readFileSync(join(repo, "release.json"), "utf8")) as Release : {}),
};
/** Raised only when an older app or server would stop working with the other. */
export const API = 1;
export const VERSION = /^\d+\.\d+\.\d+$/;
export function newer(a: string, b: string): boolean {
  const [x, y] = [a, b].map(value => value.split(".").map(Number)) as [number[], number[]];
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i]! > y[i]!;
  return false;
}
/** Finds this machine's download in a release's SHA256SUMS. */
export function pick(sums: string, arch = process.arch): { version: string; file: string; sha256: string } | undefined {
  const found = sums.match(new RegExp(`^([a-f0-9]{64}) [ *](thea-server-(\\d+\\.\\d+\\.\\d+)-linux-${arch}\\.tar\\.gz)$`, "m"));
  return found ? { sha256: found[1]!, file: found[2]!, version: found[3]! } : undefined;
}
