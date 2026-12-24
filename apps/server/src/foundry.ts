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
/** Creates a Foundry resource with one voice model. Azure shows exactly what will change and asks first. */
export async function createVoice(run: Run, root: string, region: string, preview = false): Promise<VoiceModel | undefined> {
  const me = await run("az", "ad", "signed-in-user", "show", "--query", "id", "--output", "tsv"); if (!me.ok) throw new Error("Azure did not say who is signed in. A person must sign in for this: az login");
  const group = "rg-thea", name = "thea-" + randomBytes(5).toString("hex");
  if (!(await run("az", "group", "show", "--name", group)).ok) { if (preview) throw new Error(`A preview needs the resource group ${group} to exist.`); if (!(await run("az", "group", "create", "--name", group, "--location", region)).ok) throw new Error(`Azure would not create the resource group ${group}.`); }
  const about = ["--resource-group", group, "--name", "thea-voice", "--template-file", join(root, "deploy/azure/voice.json"), "--mode", "Incremental", "--parameters", `name=${name}`, `location=${region}`, `principalId=${me.out}`];
  const made = spawnSync("az", ["deployment", "group", ...(preview ? ["what-if"] : ["create"]), ...about, ...(preview ? [] : ["--confirm-with-what-if", "--output", "none"])], { stdio: "inherit" });
  return made.status === 0 && !preview ? { account: name, deployment: "gpt-live-1.2", endpoint: `https://${name}.openai.azure.com` } : undefined;
}
