import { createHash, createPublicKey, verify } from "node:crypto";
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

/** Releases are signed with the other half of this, which is not on GitHub's download page. The Mac app and the supervisor have it too. */
export const KEY = "e/9Oy/4+MGn42yWnhdQrAc5aVy7mCniXduKBBNFHiZE=";
export interface Latest { version: string; commit: string; date: string; api: number; sums: string; from: string }
export function signed(text: string, signature: string, key = process.env.THEA_UPDATE_KEY || KEY): boolean {
  try { return verify(null, Buffer.from(text), createPublicKey({ format: "jwk", key: { kty: "OKP", crv: "Ed25519", x: Buffer.from(key, "base64").toString("base64url") } }), Buffer.from(signature.trim(), "base64")); } catch { return false; }
}
/** The newest release, or a particular one. Refuses anything that was not signed. */
export async function latest(downloads: string, version?: string): Promise<Latest> {
  if (version && !VERSION.test(version)) throw new Error("Give a version like 1.2.3.");
  const from = version ? `${downloads}/download/v${version}` : `${downloads}/latest/download`;
  const get = async (name: string) => { const answer = await fetch(`${from}/${name}`, { signal: AbortSignal.timeout(15_000) }).catch(() => undefined); if (!answer?.ok) throw new Error(version ? `Version ${version} was not found.` : "Updates could not be checked."); return answer.text(); };
  const sums = await get("SHA256SUMS"); if (!signed(sums, await get("SHA256SUMS.sig"))) throw new Error("That release is not signed by Thea's developer, so it was refused.");
  const about = await get("update.json"); if (!sums.split("\n").includes(createHash("sha256").update(about).digest("hex") + "  update.json")) throw new Error("That release is damaged, so it was refused.");
  const found = JSON.parse(about) as Latest; if (!VERSION.test(found.version) || (version && found.version !== version)) throw new Error("That release is not what it says it is, so it was refused.");
  return { ...found, sums, from };
}
