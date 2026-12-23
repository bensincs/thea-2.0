// Backup commands for the owner: setup, now, list, restore.
import { existsSync } from "node:fs";
import { chmod, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { generateX25519Identity, identityToRecipient } from "age-encryption";
import { backUp, decrypt, unpack, Vault } from "../packages/backup/src/index.js";
import { credential } from "../packages/voice/src/transport.js";
const home = resolve(process.env.THEA_HOME || "."), envFile = join(home, ".env"), [command, ...rest] = process.argv.slice(2);
if (existsSync(envFile)) process.loadEnvFile(envFile);
const say = (text: string) => process.stdout.write(text + "\n"), fail = (text: string): never => { process.stderr.write(text + "\n"); process.exit(1); };
const azure = credential(process.env.THEA_AZURE_CREDENTIAL || "default"), vault = (account = process.env.THEA_BACKUP_ACCOUNT || fail("Run setup first: THEA_BACKUP_ACCOUNT is not set.")) => new Vault(account, async () => (await azure.getToken("https://storage.azure.com/.default")).token);
const source = { home, dbPath: resolve(home, process.env.THEA_DB_PATH || ".local/thea.db") };
if (command === "setup") {
  const account = rest[0] || fail("Usage: yarn backup setup STORAGE_ACCOUNT");
  if (process.env.THEA_BACKUP_RECIPIENT && rest[1] !== "--new-key") fail("Backups are already set up. A new key cannot open older backups; add --new-key if you mean it.");
  if (!process.stdout.isTTY) fail("Run this yourself in a terminal, so the recovery key is only ever shown to you.");
  const key = await generateX25519Identity(), recipient = await identityToRecipient(key), dir = await mkdtemp(join(tmpdir(), "thea-restore-"));
  try {
    say("Making a backup…"); const made = await backUp(source, vault(account), recipient);
    say("Fetching it back and opening it with your new key…"); const found = await unpack(await decrypt(await vault(account).get(made.name), key), join(dir, "check"));
    say(`It works: ${(made.bytes / 1e6).toFixed(1)} MB, with ${found.turns} conversation turns.\n`);
    const kept = (existsSync(envFile) ? await readFile(envFile, "utf8") : "").split("\n").filter(line => !/^THEA_BACKUP_(ACCOUNT|RECIPIENT)=/.test(line)).join("\n").trimEnd();
    await writeFile(envFile, `${kept}\nTHEA_BACKUP_ACCOUNT=${account}\nTHEA_BACKUP_RECIPIENT=${recipient}\n`, { mode: 0o600 }); await chmod(envFile, 0o600);
    say("RECOVERY KEY. Save it in your password manager now. It is not stored here and cannot be shown again:\n\n  " + key + "\n\nThen restart Thea to turn on nightly backups.");
  } finally { await rm(dir, { recursive: true, force: true }); }
} else if (command === "now") { const made = await backUp(source, vault(), process.env.THEA_BACKUP_RECIPIENT || fail("Run setup first.")); say(`${made.name} (${(made.bytes / 1e6).toFixed(1)} MB)`); }
else if (command === "list") say((await vault().list()).join("\n") || "No backups yet.");
else if (command === "restore") {
  const [keyFile, dir, name, account] = rest; if (!keyFile || !dir) fail("Usage: yarn backup restore KEY_FILE EMPTY_FOLDER [NAME|latest] [STORAGE_ACCOUNT]");
  const key = (await readFile(keyFile!, "utf8")).match(/AGE-SECRET-KEY-1[A-Z0-9]+/)?.[0] || fail("That file has no recovery key in it."), from = vault(account), chosen = !name || name === "latest" ? (await from.list()).at(-1) || fail("No backups yet.") : name;
  const found = await unpack(await decrypt(await from.get(chosen), key), resolve(dir!)); say(`Restored ${chosen}, made ${found.made}, with ${found.turns} conversation turns, into ${resolve(dir!)}/thea. See README.md to put it in place.`);
} else fail("Usage: yarn backup setup|now|list|restore");
