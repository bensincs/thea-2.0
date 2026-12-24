// Reading backups. Making them is @thea/backup's job, inside the server.
import { existsSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { decrypt, unpack, Vault } from "@thea/backup";
import { credential } from "@thea/voice";

function vault(account: string) {
  if (!account) throw new Error("Give the storage account's name too: it is not known here yet.");
  const azure = credential("azure-cli"); return new Vault(account, async () => (await azure.getToken("https://storage.azure.com/.default")).token);
}
export const listBackups = (account: string) => vault(account).list();
/** Unpacks one into an empty folder and checks it. The name can be a file already here; without one, it is the latest. */
export async function fetchBackup(account: string, keyFile: string, name: string | undefined, dir: string) {
  const key = (await readFile(keyFile, "utf8")).match(/AGE-SECRET-KEY-1[A-Z0-9]+/)?.[0]; if (!key) throw new Error("That file has no recovery key in it.");
  if (name && existsSync(name)) return unpack(await decrypt(new Uint8Array(await readFile(name)), key), dir);
  const from = vault(account), chosen = !name || name === "latest" ? (await from.list()).at(-1) : name; if (!chosen) throw new Error("There are no backups yet.");
  return unpack(await decrypt(await from.get(chosen), key), dir);
}
