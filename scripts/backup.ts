// Backup commands for the owner. Setting up and turning on happens in the Mac app.
import { existsSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { decrypt, unpack, Vault } from "../packages/backup/src/index.js";
import { credential } from "../packages/voice/src/transport.js";
const home = resolve(process.env.THEA_HOME || "."), envFile = join(home, ".env"), [command, ...rest] = process.argv.slice(2);
if (existsSync(envFile)) process.loadEnvFile(envFile);
const say = (text: string) => process.stdout.write(text + "\n"), fail = (text: string): never => { process.stderr.write(text + "\n"); process.exit(1); };
const azure = credential(process.env.THEA_AZURE_CREDENTIAL || "default"), vault = (account = process.env.THEA_BACKUP_ACCOUNT || fail("Give the storage account name.")) => new Vault(account, async () => (await azure.getToken("https://storage.azure.com/.default")).token);
if (command === "list") say((await vault(rest[0]).list()).join("\n") || "No backups yet.");
else if (command === "restore") {
  const [keyFile, dir, name, account] = rest; if (!keyFile || !dir) fail("Usage: yarn backup restore KEY_FILE EMPTY_FOLDER [NAME|latest] [STORAGE_ACCOUNT]");
  const key = (await readFile(keyFile!, "utf8")).match(/AGE-SECRET-KEY-1[A-Z0-9]+/)?.[0] || fail("That file has no recovery key in it."), from = vault(account), chosen = !name || name === "latest" ? (await from.list()).at(-1) || fail("No backups yet.") : name;
  const found = await unpack(await decrypt(await from.get(chosen), key), resolve(dir!)); say(`Restored ${chosen}, made ${found.made}, with ${found.turns} conversation turns, into ${resolve(dir!)}/thea. See README.md to put it in place.`);
} else fail("Usage: yarn backup list|restore");
