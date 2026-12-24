import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";

/** Reads and adds settings in a .env file, keeping everything else in it as it was. */
export function readEnv(file: string): Record<string, string> {
  const found: Record<string, string> = {};
  if (existsSync(file)) for (const line of readFileSync(file, "utf8").split("\n")) { const match = line.match(/^\s*([A-Z][A-Z0-9_]*)=(.*)$/); if (match) found[match[1]!] = match[2]!.trim().replace(/^(["'])(.*)\1$/, "$2"); }
  return found;
}
export function writeEnv(file: string, values: Record<string, string | undefined>) {
  let text = existsSync(file) ? readFileSync(file, "utf8") : "# Thea's settings. The Mac app's Server page can change most of them, and what it saves wins.\n";
  for (const [key, value] of Object.entries(values)) {
    if (value === undefined) continue;
    if (/[\r\n"'`$\\]/.test(value)) throw new Error(`${key} has characters that are not allowed.`);
    const line = `${key}=${/[\s#]/.test(value) ? `"${value}"` : value}`, old = new RegExp(`^\\s*${key}=.*$`, "m");
    text = old.test(text) ? text.replace(old, () => line) : text.replace(/\n*$/, "\n") + line + "\n";
  }
  writeFileSync(file + ".new", text, { mode: 0o600 }); renameSync(file + ".new", file);
}
