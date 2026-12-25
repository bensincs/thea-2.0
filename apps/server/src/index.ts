import { existsSync,appendFileSync,mkdirSync } from "node:fs";
import { basename,dirname,join,resolve } from "node:path";
import type { Store } from "@thea/db";
import { config, repo } from "./config.js";
import { createApp } from "./app.js";
import { accounts, Brain, SignIns, findModel, sdkDriver, usualModel, usualProvider } from "@thea/brain";
import { checkFoundry, credential, foundryTransport, VoiceError } from "@thea/voice";
import type { Live } from "./settings.js";
import { Vault } from "@thea/backup";
import { checks } from "./checks.js";
import { release } from "./version.js";
import { installedUpdater, sourceUpdater, Updates } from "./updates.js";

try {
  const home=resolve(process.env.THEA_HOME||repo);
  if (existsSync(join(home, ".env"))) process.loadEnvFile(join(home, ".env"));
  const settings = config();
  // Only the helper needs it; Thea's shell and workers must not inherit it.
  delete process.env.THEA_TAILSCALE_AUTHKEY;
  const terminal=!settings.trial&&!!process.stdin.isTTY&&!!process.stdout.isTTY&&process.env.THEA_BRAIN_TERMINAL!=="false";
  if(terminal)mkdirSync(join(home,".local"),{recursive:true,mode:0o700});
  const log = (event: string, code: string) => {
    const line=JSON.stringify({ time: new Date().toISOString(), event, code });
    if(terminal)appendFileSync(join(home,".local/server.log"),line+"\n",{mode:0o600});
    else console.log(line);
  };
  let notice=():string|undefined=>undefined;
  // Any account Pi is signed in to will do. With nothing chosen, she uses what Pi itself would.
  let signedIn: { provider: string; id: string }[] = [];
  const lookAgain = async () => { const found = await accounts(); signedIn = found.flatMap(account => account.models.map(model => ({ provider: account.id, id: model.id.slice(account.id.length + 1) }))); return found; };
  if (!settings.trial) await lookAgain().catch(() => {});
  const full = (wanted: string) => { const found = wanted && findModel(wanted, signedIn, usualProvider(settings.brainCwd)); return found ? found.provider + "/" + found.id : wanted; };
  if (signedIn.length && (!settings.brainModel || !settings.workerModel)) { const usual = await usualModel(settings.brainCwd).catch(() => undefined) || ""; settings.brainModel ||= usual; settings.workerModel ||= usual; }
  const defaults: Live = { foundryEndpoint: settings.endpoint, voiceModel: settings.deployment, azureSignIn: settings.credential, voiceIdleMinutes: Math.min(30, Math.max(1, Math.round(settings.voicePolicy.idleMs / 60_000))), brainModel: settings.brainModel, brainThinking: settings.brainThinking, workersEnabled: settings.workerEnabled && !!settings.workerModel, workerModel: settings.workerModel, workerThinking: settings.workerThinking, workerLimit: settings.workerLimit, autonomyEnabled: settings.autonomy.enabled, autonomyPerHour: settings.autonomy.maxRunsPerHour };
  // Read for every call, so a change in the app applies to the next one.
  const transport = { async open(...call: Parameters<ReturnType<typeof foundryTransport>["open"]>) {
    const now = app.settings!.values(); if (!now.foundryEndpoint || !now.voiceModel) throw new VoiceError("not_set_up", "Set up voice first, in the Mac app's Settings.", 503);
    return foundryTransport(now.foundryEndpoint, now.voiceModel, now.azureSignIn).open(...call);
  } };
  // An installed copy knows where it came from. Her source code follows the same releases when the supervisor runs it.
  const packaged = basename(dirname(repo.replace(/\/$/, ""))) === "versions", downloads = (process.env.THEA_RELEASES || release.downloads || "https://github.com/bensincs/thea-2.0/releases").replace(/\/$/, "");
  const updates = settings.trial || !(packaged || existsSync(join(home, ".local/releases/supervisor.lock"))) ? undefined : (store: Store, timezone: () => string) => new Updates(store, { version: release.version, downloads, timezone, updater: packaged ? installedUpdater(home) : sourceUpdater(home, { dbPath: settings.dbPath, port: settings.port }) });
  const app = createApp({ ...settings, updates, version: release.version, checks: settings.trial ? undefined : health => { const now = app.settings!.values(); return checks({ home, health, voice: { endpoint: now.foundryEndpoint, model: now.voiceModel, signIn: now.azureSignIn } }); }, iconsDir: join(settings.home, ".local/icons"), backups: settings.trial ? undefined : { source: settings, defaults: settings.backup, vault: (account, signIn) => { const azure = credential(signIn); return new Vault(account, async () => (await azure.getToken("https://storage.azure.com/.default")).token); } }, live: settings.trial ? undefined : { defaults, accounts: lookAgain, full, signIns: new SignIns(), usual: () => usualModel(settings.brainCwd), checkVoice: now => checkFoundry(now.foundryEndpoint, now.voiceModel, now.azureSignIn) }, dispatcher:settings.board&&!settings.trial?{root:settings.workerRoot,workerExtension:settings.workerExtension,model:settings.workerModel,thinking:settings.workerThinking,serverUrl:"http://127.0.0.1:"+settings.port,limit:settings.workerLimit}:undefined, transport: settings.trial?{async open(){throw new Error("Voice is disabled during trial.");}}:transport, log,
    brainFactory: settings.trial?undefined:(approvals,changed,jobs,evolution,identity,schedules,live,style,whiteboard)=>{const brain:Brain=new Brain(live?.brainModel??settings.brainModel,live?.brainThinking??settings.brainThinking,
      (model,thinking)=>sdkDriver({cwd:settings.brainCwd,sessionDir:settings.brainSessionDir,model,thinking,approvals,jobs,mcp:settings.brainMcp,terminal,notice:()=>notice(),evolution,identity,schedules,style,whiteboard,from:()=>brain.chat(),releaseSkills:evolution?join(repo,".pi/skills"):undefined}),changed,45_000,()=>JSON.stringify({ownersLocalTime:identity?.localTime()||"unknown",repositories:settings.repos,jobs:jobs?.list().filter(j=>!["done","cancelled"].includes(j.state)).map(({id,title,cwd,useWorktree,state,question,update})=>({id,title,cwd,useWorktree,state,question,update}))||[],boardConfigured:!!jobs,selfUpdates:evolution?.list()}));return brain;},
  });
  notice=()=>app.tunnel?.notice();
  app.server.listen(settings.port, "127.0.0.1", () => log("listening", String(settings.port)));
  app.server.once("error", error => { if ((error as NodeJS.ErrnoException).code === "EADDRINUSE") console.error(`Port ${settings.port} is already in use. Stop what is using it, or change THEA_PORT.`); log("server_failed", "listen_failed"); void app.close().finally(() => { process.exitCode = 1; }); });
  const stop = () => { log("stopping", "signal"); void app.close().catch(() => { process.exitCode = 1; }); };
  process.once("SIGINT", stop); process.once("SIGTERM", stop);
} catch (error) {
  // Only our own messages are safe to show: others could quote a private file.
  const message = error instanceof Error && error.constructor === Error && /^(Invalid )?THEA_|^Invalid /.test(error.message) ? error.message : "Check .env against .env.example.";
  console.error(JSON.stringify({ event: "startup_failed", code: "invalid_configuration", message }));
  process.exitCode = 1;
}
