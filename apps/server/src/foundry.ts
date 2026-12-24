import { join } from "node:path";
import { randomBytes } from "node:crypto";
import { spawnSync } from "node:child_process";
import type { Run } from "./checks.js";

export interface VoiceModel { endpoint: string; deployment: string; account: string }
/** Live voice models the signed-in person can already see. Only reads. */
export async function findVoice(run: Run): Promise<VoiceModel[]> {
  const listed = await run("az", "cognitiveservices", "account", "list", "--output", "json"); if (!listed.ok) return [];
  const accounts = (JSON.parse(listed.out) as { name: string; resourceGroup: string; kind: string; properties: { customSubDomainName?: string } }[]).filter(account => ["AIServices", "OpenAI"].includes(account.kind) && account.properties.customSubDomainName).slice(0, 40);
  return (await Promise.all(accounts.map(async account => {
    const found = await run("az", "cognitiveservices", "account", "deployment", "list", "--name", account.name, "--resource-group", account.resourceGroup, "--output", "json"); if (!found.ok) return [];
    return (JSON.parse(found.out) as { name: string; properties: { model?: { name?: string } } }[]).filter(item => item.properties.model?.name?.startsWith("gpt-live")).map(item => ({ account: account.name, deployment: item.name, endpoint: `https://${account.properties.customSubDomainName}.openai.azure.com` }));
  }))).flat();
}
const GROUP = "rg-thea";
/** Runs one of the files that came with this version. Azure shows exactly what will change and asks first. */
async function deploy(run: Run, root: string, what: "voice" | "backup", region: string, extra: string[]): Promise<Record<string, { value: string }> | undefined> {
  const me = await run("az", "ad", "signed-in-user", "show", "--query", "id", "--output", "tsv"); if (!me.ok) throw new Error("Azure did not say who is signed in. A person must sign in for this: az login");
  if (!(await run("az", "group", "show", "--name", GROUP)).ok && !(await run("az", "group", "create", "--name", GROUP, "--location", region)).ok) throw new Error(`Azure would not create the resource group ${GROUP}.`);
  // Azure also reports success when the answer is no. A name of its own shows whether this one really ran.
  const name = `thea-${what}-${Date.now()}`, made = spawnSync("az", ["deployment", "group", "create", "--resource-group", GROUP, "--name", name, "--template-file", join(root, `deploy/azure/${what}.json`), "--mode", "Incremental", "--parameters", `location=${region}`, `principalId=${me.out}`, ...extra, "--confirm-with-what-if", "--output", "none"], { stdio: "inherit" });
  if (made.status !== 0) return undefined;
  const shown = await run("az", "deployment", "group", "show", "--resource-group", GROUP, "--name", name, "--query", "properties.outputs", "--output", "json"); return shown.ok ? JSON.parse(shown.out) : undefined;
}
/** A Foundry resource with one voice model. */
export async function createVoice(run: Run, root: string, region: string): Promise<VoiceModel | undefined> {
  const account = "thea-" + randomBytes(5).toString("hex"), made = await deploy(run, root, "voice", region, [`name=${account}`]);
  return made && { account, deployment: made.deployment!.value, endpoint: `https://${account}.openai.azure.com` };
}
/** Private storage for encrypted backups. Asked twice, it finds the same one again. */
export async function createBackupStorage(run: Run, root: string, region: string): Promise<string | undefined> { return (await deploy(run, root, "backup", region, ['tags={"app":"thea"}']))?.account?.value; }
