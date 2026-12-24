import { existsSync, readFileSync } from "node:fs";
import type { BoardConfig } from "@thea/vikunja";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
export const repo = fileURLToPath(new URL("../../../", import.meta.url));
export function config(env = process.env) {
  // An installed copy has no source, so there is nothing for her to change.
  const source=existsSync(join(repo,".git"));
  const home=resolve(env.THEA_HOME||repo),trial=env.THEA_TRIAL==="true";
  const dbPath=resolve(home,env.THEA_DB_PATH||".local/thea.db");
  if(trial&&(!env.THEA_DB_PATH||!dbPath.startsWith(resolve(home,".local/releases/trials")+"/")))throw new Error("Trial requires an isolated database under .local/releases/trials.");
  const port = Number(env.THEA_PORT || 4310);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("THEA_PORT must be 1..65535.");
  // Left out on a new server: it is then set up in the Mac app.
  let endpoint: URL | undefined;
  try { endpoint = env.THEA_FOUNDRY_ENDPOINT ? new URL(env.THEA_FOUNDRY_ENDPOINT) : undefined; } catch { throw new Error("Invalid THEA_FOUNDRY_ENDPOINT."); }
  if (endpoint && (endpoint.protocol !== "https:" || endpoint.username || endpoint.password || endpoint.search || endpoint.hash || endpoint.pathname !== "/"))
    throw new Error("THEA_FOUNDRY_ENDPOINT must be an HTTPS resource origin with no credentials.");
  let publicOrigin: string | undefined;
  if (env.THEA_PUBLIC_ORIGIN) {
    try { publicOrigin = new URL(env.THEA_PUBLIC_ORIGIN).origin; } catch { throw new Error("Invalid THEA_PUBLIC_ORIGIN."); }
    if (publicOrigin !== env.THEA_PUBLIC_ORIGIN) throw new Error("THEA_PUBLIC_ORIGIN must be an exact origin.");
  }
  const boardFile=resolve(home,env.THEA_VIKUNJA_CONFIG||".local/vikunja/thea.json");
  const board:BoardConfig|undefined=!trial&&env.THEA_VIKUNJA_CONFIG!=="off"&&existsSync(boardFile)?JSON.parse(readFileSync(boardFile,"utf8")):undefined;
  const rawRepos:Record<string,unknown>=env.THEA_REPOS?JSON.parse(env.THEA_REPOS):source?{thea:repo}:{home:homedir()};
  if(!rawRepos||typeof rawRepos!=="object"||Array.isArray(rawRepos))throw new Error("THEA_REPOS must map aliases to paths.");
  const repos:Record<string,string>={};for(const [alias,path]of Object.entries(rawRepos)){if(!/^[a-zA-Z0-9_-]+$/.test(alias)||typeof path!=="string"||!path)throw new Error("Invalid repository alias or path.");repos[alias]=resolve(home,path);}
  const workerLimit=Number(env.THEA_WORKER_LIMIT||2);if(!Number.isInteger(workerLimit)||workerLimit<1||workerLimit>2)throw new Error("THEA_WORKER_LIMIT must be 1 or 2.");
  const autonomyMax=Number(env.THEA_AUTONOMY_MAX_RUNS_PER_HOUR||120);if(!Number.isInteger(autonomyMax)||autonomyMax<1||autonomyMax>1000)throw new Error("Invalid autonomy run budget.");
  const idleMs=Number(env.THEA_VOICE_IDLE_MS||120000),rotateMs=Number(env.THEA_VOICE_ROTATE_MS||900000);
  if(!Number.isSafeInteger(idleMs)||idleMs<15000||!Number.isSafeInteger(rotateMs)||rotateMs<65000)throw new Error("Invalid voice idle or rotation duration.");
  const whatsappAllow=(env.THEA_WHATSAPP_ALLOW||"").split(",").map(value=>value.trim()).filter(Boolean);
  if(whatsappAllow.some(value=>! /^[1-9]\d{4,14}$/.test(value)))throw new Error("THEA_WHATSAPP_ALLOW must contain phone digits with country codes.");
  // Managed in the Mac app. Old environment settings are only copied in the first time.
  const whatsapp=!trial?{dir:resolve(home,".local/whatsapp"),first:{enabled:env.THEA_WHATSAPP_ENABLED==="true",allow:whatsappAllow}}:undefined;
  const name=(env.THEA_TAILSCALE_NAME||"thea").toLowerCase();if(!/^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$/.test(name)||name.startsWith("thea-app-"))throw new Error("THEA_TAILSCALE_NAME must be a short machine name.");
  const tunnel=!trial&&env.THEA_TAILSCALE!=="false"?{binary:resolve(repo,"packages/tailnet/dist/thea-tunnel"),dir:resolve(home,".local/tailscale"),name,key:env.THEA_TAILSCALE_AUTHKEY||undefined}:undefined;
  // Managed in the app. The environment only supplies starting values.
  const backup={account:env.THEA_BACKUP_ACCOUNT||undefined,recipient:env.THEA_BACKUP_RECIPIENT||undefined};
  if(backup.account&&!/^[a-z0-9]{3,24}$/.test(backup.account)||backup.recipient&&!/^age1[a-z0-9]{40,}$/.test(backup.recipient))throw new Error("Invalid backup settings. Set backups up in the Mac app.");
  return {home,trial,tunnel,backup,releaseId:env.THEA_RELEASE_ID,evolution:!trial&&env.THEA_RELEASES_ENABLED==="true"&&source?{home,source:repo,dbPath,port}:undefined,whatsapp,voicePolicy:{idleMs,rotateMs}, autonomy:{enabled:!trial&&env.THEA_AUTONOMY_ENABLED!=="false",maxRunsPerHour:autonomyMax},brainMcp:!trial&&env.THEA_BRAIN_MCP!=="false",board,repos,port,workerEnabled:!trial&&env.THEA_WORKERS_ENABLED!=="false",workerLimit,workerModel:env.THEA_WORKER_MODEL||"",workerThinking:env.THEA_WORKER_THINKING||"high",workerRoot:resolve(home,".local/workers"),workerExtension:resolve(repo,"pi-extensions/worker/dist/index.js"), endpoint: endpoint?.origin||"", deployment: env.THEA_LIVE_DEPLOYMENT||"", credential: env.THEA_AZURE_CREDENTIAL || "default",
    brainCwd:resolve(home,env.THEA_BRAIN_CWD||"."),brainModel: env.THEA_BRAIN_MODEL || "", brainThinking: env.THEA_BRAIN_THINKING || "low",
    brainSessionDir: resolve(home, env.THEA_BRAIN_SESSION_DIR || ".local/brain"),
    dbPath, publicOrigin:trial?undefined:publicOrigin };
}
