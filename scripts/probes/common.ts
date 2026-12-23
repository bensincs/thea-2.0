import { mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import type { IncomingMessage, ServerResponse, Server } from "node:http";
import type { AddressInfo } from "node:net";

export function required(name: string, env = process.env): string {
  const value = env[name]?.trim();
  if (!value) throw new Error(`Missing ${name}. See .env.example.`);
  return value;
}

export function positiveInt(value: string, name: string): number {
  const result = Number(value);
  if (!/^\d+$/.test(value) || !Number.isSafeInteger(result) || result <= 0)
    throw new Error(`${name} must be a positive integer.`);
  return result;
}

export function endpoint(value: string, name: string, httpsOnly = false): URL {
  const url = new URL(value);
  if (url.username || url.password || url.search || url.hash)
    throw new Error(`${name} must not contain credentials, query or fragment.`);
  const local = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
  if (url.protocol !== "https:" && !(url.protocol === "http:" && local && !httpsOnly))
    throw new Error(`${name} requires HTTPS (HTTP is allowed only on loopback).`);
  return url;
}

export async function saveReport(name: string, report: unknown): Promise<string> {
  const dir = resolve(".local/probes");
  await mkdir(dir, { recursive: true, mode: 0o700 });
  const path = resolve(dir, `${name}.json`);
  await writeFile(path, JSON.stringify(report, null, 2) + "\n", { mode: 0o600 });
  return path;
}

export async function readBody(req: IncomingMessage, limit = 128 * 1024): Promise<Buffer> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    const bytes = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    size += bytes.length;
    if (size > limit) throw new Error("Request too large.");
    chunks.push(bytes);
  }
  return Buffer.concat(chunks);
}

export function reply(res: ServerResponse, status: number, body: string, type = "text/plain"): void {
  res.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" });
  res.end(body);
}

export async function listen(server: Server, port: number): Promise<number> {
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, "127.0.0.1", () => { server.off("error", reject); resolve(); });
  });
  return (server.address() as AddressInfo).port;
}

export function main(run: () => Promise<void>): void {
  run().catch(error => {
    // Don't print provider bodies, request headers, tokens or credential errors.
    console.error(error instanceof Error ? error.message : "Probe failed.");
    process.exitCode = 1;
  });
}
