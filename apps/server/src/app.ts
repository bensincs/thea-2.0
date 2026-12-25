import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { randomBytes, timingSafeEqual } from "node:crypto";
import type { AddressInfo } from "node:net";
import { Store, Identity, IdentityError, Style, StyleError } from "@thea/db";
import { VoiceService, VoiceError, type Transport, type VoicePolicy } from "@thea/voice";
import { Jobs, JobError, Dispatcher, type DispatcherConfig } from "@thea/jobs";
import { Vikunja, signature, webhookProxy, type Board, type BoardConfig } from "@thea/vikunja";
import { Supervisor,type AutonomyOptions } from "@thea/brain";
import { SignInError, type SignIns } from "@thea/brain";
import {type WhiteboardPort,Evolution,type EvolutionOptions} from "@thea/tools";
import { Approvals } from "@thea/policy";
import { Tunnel, type TunnelOptions } from "./tunnel.js";
import type { Check, Health } from "./checks.js";
import { API } from "./version.js";
import { UpdateError, type Updates } from "./updates.js";
import { AnnotationError, Icons, Whiteboard } from "./whiteboard.js";
import { Settings, SettingError, type Appliers, type Live } from "./settings.js";
import { BackupError, Backups, type Source, type Vault } from "@thea/backup";
import { Schedules, ScheduleError } from "@thea/schedule";
import {WhatsAppService,WhatsAppError,baileysTransport,type TextTransport,type WhatsAppSettings} from "@thea/whatsapp";
import { requestMode, type BrainPort, type ServerEvent, type Update } from "@thea/shared";
import { DEVICES, type Device } from "@thea/shared";

class HttpError extends Error { constructor(readonly status: number, message: string) { super(message); } }
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
async function rawBody(req: IncomingMessage):Promise<Buffer>{
  if (Number(req.headers["content-length"]) > 128 * 1024) throw new HttpError(413, "Request too large.");
  let size = 0; const chunks: Buffer[] = [];
  for await (const chunk of req) {
    const bytes = Buffer.from(chunk); size += bytes.length;
    if (size > 128 * 1024) throw new HttpError(413, "Request too large.");
    chunks.push(bytes);
  }
  return Buffer.concat(chunks);
}
async function body(req: IncomingMessage): Promise<Record<string, unknown>> {
  const raw=await rawBody(req);
  try {
    const value: unknown = JSON.parse(raw.toString());
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error();
    return value as Record<string, unknown>;
  } catch { throw new HttpError(400, "Expected a JSON object."); }
}
function json(res: ServerResponse, status: number, data: unknown) {
  res.writeHead(status, { "Content-Type": "application/json" }); res.end(JSON.stringify(data));
}
export function createApp(options: { dbPath: string; transport: Transport; trial?:boolean;updates?:(store:Store,timezone:()=>string)=>Updates;iconsDir?:string;tunnel?:TunnelOptions;backups?:{source:Source;defaults:{account?:string;recipient?:string};vault:(account:string,signIn:string)=>Vault};live?:{defaults:Live}&Pick<Appliers,"checkVoice"|"accounts"|"full">&{signIns?:SignIns;usual?:()=>Promise<string|undefined>};releaseId?:string;version?:string;checks?:(health:Health)=>Promise<Check[]>;evolution?:EvolutionOptions; whatsapp?:{dir:string;first:WhatsAppSettings};whatsappTransport?:TextTransport; publicOrigin?: string; leaseMs?: number;voicePolicy?:VoicePolicy; log?: (event: string, code: string) => void; autonomy?:AutonomyOptions;dispatcher?:DispatcherConfig;board?:BoardConfig;boardAdapter?:Board;repos?:Record<string,string>;brainFactory?: (approvals:Approvals, changed:(health:ReturnType<BrainPort["health"]>)=>void,jobs?:Jobs,evolution?:Evolution,identity?:Identity,schedules?:Schedules,live?:Live,style?:Style,whiteboard?:WhiteboardPort)=>BrainPort }) {
  if(options.trial&&(options.brainFactory||options.board||options.boardAdapter||options.dispatcher||options.whatsapp||options.tunnel||options.backups||options.evolution||options.autonomy?.enabled))throw new Error("Trial must disable all live integrations.");
  const store = new Store(options.dbPath);
  const listeners = new Set<(event: ServerEvent) => void>();
  const streams = new Set<ServerResponse>();
  const clients = new Map<string, { csrf: string; touched: number }>();
  const publish = (update: Update) => {
    const event = store.event(update);
    for (const listener of listeners) listener(event);
  };
  const identity = new Identity(store), style = new Style(store);
  const whiteboard = new Whiteboard(store, new Icons(options.iconsDir)); whiteboard.changed = data => publish({ type: "whiteboard", data });
  style.changed = data => publish({ type: "style", data });
  const settings = options.live && new Settings(store, options.live.defaults, {
    checkVoice: options.live.checkVoice, accounts: options.live.accounts, full: options.live.full,
    async applyBrain(live) {
      if (!brain?.change) throw new SettingError("The brain is not connected.", 503);
      try { await brain.change(live.brainModel, live.brainThinking); } catch (error) { throw new SettingError(error instanceof Error ? error.message : "That model could not start.", 409); }
    },
    apply(live) { dispatcher?.configure({ model: live.workerModel, thinking: live.workerThinking, limit: live.workerLimit, enabled: live.workersEnabled }); supervisor?.configure(live.autonomyEnabled, live.autonomyPerHour); },
  });
  // Built before the parts it speaks through, which are only used once a reminder is due.
  const schedules = new Schedules(store, {
    timezone:()=>identity.view().timezone,
    speak:text=>voice.speak(text),owner:()=>whatsapp?.owner(),message:(id,text,to)=>whatsapp?.notify(id,text,to)??false,
    show:(id,text)=>publish({type:"reminder",data:{id,text}}),
    async run(task){
      if(!brain)throw new Error("No brain");
      if(supervisor?.health().paused)return "I did not do this because background work is paused: "+task;
      const result=await brain.ask({id:"schedule:"+randomBytes(8).toString("hex"),source:"event",mode:"ask",turns:[],progress(){},limitMs:180_000,text:"Your owner asked you earlier to do the following at this time. It is their own instruction, so carry it out now, then reply with only what they should be told, as you would say it to them:\n"+task});
      if(result.status!=="answered"||!result.answer)throw new Error("Interrupted");
      return result.answer;
    },
  });
  const approvals = new Approvals(store,approval=>publish({type:"approval",data:approval}));
  const jobs=new Jobs(store,options.boardAdapter||(options.board?new Vikunja(options.board):undefined),options.repos||{},job=>publish({type:"job",data:job}));
  const evolution=options.evolution&&jobs.board?new Evolution(jobs,options.evolution,release=>store.transaction(()=>{
    publish({type:"release",data:release});
    const fresh=store.db.prepare("INSERT OR IGNORE INTO settings(key,value) VALUES(?,'1')").run("release_seen:"+release.id+":"+release.state).changes;
    if(!fresh)return;
    store.decision(release.approvedBy||"supervisor",release.id,"self_update_"+release.state,{commit:release.commit,outcome:release.outcome});
    const action="Review self-update "+release.id;
    if(release.state==="ready")approvals.request(action+" at commit "+release.commit+". Read get_self_updates, review tests and trial, then decide whether to release_self for the assigned goal.");
    if(["approved","live","rolled_back","failed","cancelled"].includes(release.state))for(const item of approvals.list().filter(item=>item.action.startsWith(action)))approvals.approve(item.id);
    if((release.state==="failed"||release.state==="rolled_back")&&release.goal!=="Operator bootstrap")approvals.request("Investigate self-update "+release.id+": "+(release.error||release.state)+". Read get_self_updates; do not blindly retry or bypass protected-path refusals.");
    const announce=(key:string,text:string)=>store.db.prepare("INSERT OR IGNORE INTO announcements(event_key,job_id,kind,text,priority,created) VALUES(?,?,'done',?,1,?)").run(key,release.jobId||release.id,text,Date.now());
    if(release.state==="approved")announce("release:"+release.id,"The self-update is approved. I will restart after the voice session ends. Running workers will stay up.");
    if(["live","rolled_back","failed","cancelled"].includes(release.state)){
      store.db.prepare("UPDATE announcements SET state='superseded' WHERE event_key=? AND state='pending'").run("release:"+release.id);
      if(release.approvedBy&&release.goal!=="Operator bootstrap")announce("release_result:"+release.id+":"+release.state,release.state==="live"?"The self-update is live. You can carry on.":release.state==="rolled_back"?"The self-update did not start successfully, so the previous version is running again.":"The self-update was not released. Check its result before retrying.");
      if(release.state==="live"&&release.goal!=="Operator bootstrap")approvals.request("Verify deployed self-update "+release.id+" at commit "+release.commit+". Read get_self_updates, confirm the live outcome and record the verification with approve_request.");
    }
  })):undefined;
  const brain:BrainPort|undefined=options.brainFactory?.(approvals,health=>publish({type:"brain",data:health}),jobs.board?jobs:undefined,evolution,identity,schedules,settings?.values(),style,{view:()=>whiteboard.view(),put:input=>whiteboard.put(input),turn:on=>whiteboard.turn(on),describe:()=>whiteboard.describe(),clear:()=>whiteboard.clear(),icons:query=>whiteboard.icons.find(query),allowed:()=>brain?.conversing?.()??true});
  const signIns=options.live?.signIns;
  if(signIns)signIns.changed=async(kind,provider)=>{
    store.decision("owner","accounts","account_"+kind,{provider});const state=brain?.health().state;
    // Signing in again may be the cure for a brain that stopped, so it is started afresh then.
    await settings!.accountsChanged(kind==="added"?await options.live!.usual?.():undefined,kind==="removed"||state==="error"||state==="setup").catch(error=>{if(kind==="added")throw error;});
  };
  schedules.mayChange=()=>brain?.conversing?.()??true;
  identity.mayLearn=()=>brain?.conversing?.()??true;
  jobs.start();
  const whatsapp=brain&&options.whatsapp?new WhatsAppService(store,brain,options.whatsappTransport||baileysTransport(options.whatsapp),publish,event=>options.log?.(event,"whatsapp"),options.whatsapp.first):undefined;
  const proxy=options.board?.proxyPort?webhookProxy(()=>"http://127.0.0.1:"+(server.address() as AddressInfo).port+"/hooks/vikunja"):undefined;
  const starting=settings?.values();
  const dispatcher=options.dispatcher&&jobs.board?new Dispatcher(jobs,starting?{...options.dispatcher,model:starting.workerModel,thinking:starting.workerThinking,limit:starting.workerLimit,enabled:starting.workersEnabled}:options.dispatcher):undefined;
  const supervisor=brain&&options.autonomy?new Supervisor(store,brain,settings?{...options.autonomy,enabled:settings.values().autonomyEnabled,maxRunsPerHour:settings.values().autonomyPerHour}:options.autonomy,health=>publish({type:"autonomy",data:health})):undefined;
  if(supervisor){brain!.onStop=()=>supervisor.pause();for(const job of jobs.list().filter(job=>!["done","cancelled"].includes(job.state)))store.autonomousEvent("job",job.id,job);for(const request of approvals.list())store.autonomousEvent("approval",request.id,request);}
  const voice = new VoiceService(store, options.transport, publish, options.leaseMs,brain,(stage,time)=>options.log?.(stage,String(time)),{...options.voicePolicy,...(settings?{get idleMs(){return settings.values().voiceIdleMinutes*60_000;}}:{}),localTime:()=>identity.localTime(),identity:()=>identity.view(),context:()=>JSON.stringify({jobs:jobs.list().filter(job=>!["done","cancelled"].includes(job.state)).slice(0,6).map(({title,state})=>({title,state})),latestDecision:supervisor?.health().lastSummary})});
  identity.changed=what=>voice.identityChanged(what);
  const snapshot = () => ({ style:style.view(),whiteboard:whiteboard.view(),releaseId:options.releaseId,voice: voice.status, turns: store.turns(), brain:brain?.health(), approvals:approvals.list(),jobs:jobs.list(),autonomy:supervisor?.health() });
  const from=options.backups,backups=from?new Backups(store,from.source,account=>from.vault(account,settings?.values().azureSignIn||"default"),from.defaults,()=>identity.view().timezone,text=>{const id="backup:"+Date.now();whatsapp?.notify(id,text);publish({type:"reminder",data:{id,text}});},event=>options.log?.(event,"backup")):undefined;
  const tunnel=options.tunnel?new Tunnel(options.tunnel,event=>options.log?.(event,"tailscale")):undefined;
  const updates=options.updates?.(store,()=>identity.view().timezone||Intl.DateTimeFormat().resolvedOptions().timeZone);
  let stopping = false;
  const health = () => ({ ok: !brain || brain.health().state!=="error", phase: evolution?8:options.voicePolicy?6:dispatcher?4:jobs.board?3:brain?2:1, trial:!!options.trial,version:options.version,releaseId:options.releaseId,evolution:evolution?.health(),voice: voice.status.state, brain: brain?.health() || "not-connected", board:{configured:!!jobs.board,error:jobs.lastError}, workers:{enabled:!!dispatcher?.enabled(),paused:jobs.paused(),active:jobs.runs().length,model:dispatcher?.model()},autonomy:supervisor?.health(),announcements:voice.announcements.health(),whatsapp:whatsapp?.health()||{enabled:false,state:"off"},tailscale:tunnel?.health()||{state:"off"},backup:backups?.health()||{state:"off"} });
  const server = createServer((req, res) => {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'");
    void handle(req, res).catch(error => {
      const known = error instanceof HttpError || error instanceof VoiceError || error instanceof JobError || error instanceof WhatsAppError || error instanceof UpdateError || error instanceof IdentityError || error instanceof ScheduleError || error instanceof SettingError || error instanceof BackupError || error instanceof StyleError || error instanceof SignInError || error instanceof AnnotationError;
      options.log?.("request_failed", error instanceof VoiceError ? error.code : known ? "bad_request" : "internal");
      if (res.destroyed) return;
      if (res.headersSent) { res.end(); return; }
      if (error instanceof VoiceError && error.retryAfter) res.setHeader("Retry-After", String(error.retryAfter));
      json(res, known ? error.status : 500, { error: known ? error.message : "The request failed.", code: error instanceof VoiceError ? error.code : "request_failed" });
    });
  });
  // Said once at the start, so the log explains a part that is off.
  if(options.checks)server.once("listening",()=>{void options.checks!(health()).then(found=>{for(const check of found)if(check.state!=="ok"&&["disk","azure","voice","models","workers","git"].includes(check.id))options.log?.("check_"+check.state,check.id+": "+check.detail+(check.fix?" "+check.fix:""));}).catch(()=>{});});
  if(tunnel)server.once("listening",()=>tunnel.start((server.address() as AddressInfo).port));
  if(!options.trial)server.once("listening",()=>schedules.start());
  if(backups)server.once("listening",()=>backups.nightly.start());
  if(updates)server.once("listening",()=>updates.begin());
  if(evolution)server.once("listening",()=>evolution.start());
  if(whatsapp)server.once("listening",()=>{void whatsapp.start();});
  if(dispatcher)server.once("listening",()=>dispatcher.start());
  if(supervisor)server.once("listening",()=>supervisor.start());
  if(proxy){proxy.on("error",()=>{jobs.lastError="Webhook proxy unavailable; reconciliation remains active.";});proxy.listen(options.board!.proxyPort,"127.0.0.1");}
  async function handle(req: IncomingMessage, res: ServerResponse) {
    const port = (server.address() as AddressInfo).port;
    // Tailscale serves https://machine.tailnet.ts.net and keeps that Host. Nobody else can point those names here,
    // so a website still cannot reach Thea through a visitor's browser.
    const host = String(req.headers.host || "").toLowerCase(), tailnet = /^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$/.test(host) ? "https://" + host : undefined;
    const origins = [`http://127.0.0.1:${port}`, options.publicOrigin, tailnet].filter((value): value is string => !!value);
    const origin = origins.find(value => new URL(value).host === host) || origins[0]!;
    const path = new URL(req.url || "/", origin).pathname;
    const localService=req.method==="POST"&&(path.startsWith("/internal/jobs/")||path==="/hooks/vikunja")&&req.headers.host==="127.0.0.1:"+port&&!req.headers.origin&&!req.headers["sec-fetch-site"]&&["127.0.0.1","::1","::ffff:127.0.0.1"].includes(req.socket.remoteAddress||"");
    if (!localService&&(host !== new URL(origin).host || (req.headers.origin && req.headers.origin !== origin) ||
        req.headers["sec-fetch-site"] === "cross-site"))
      throw new HttpError(403, "Use Thea's configured origin.");
    if (stopping) throw new HttpError(503, "Thea is stopping.");
    if(req.method==="POST"&&path==="/hooks/vikunja"){
      const raw=await rawBody(req);const header=req.headers["x-vikunja-signature"];
      if(!options.board||!signature(raw,typeof header==="string"?header:undefined,options.board.secret))throw new HttpError(401,"Invalid webhook signature.");
      jobs.webhook(raw);json(res,202,{ok:true});return;
    }
    const workerRoute=path.match(/^\/internal\/jobs\/([a-f0-9-]+)\/(boot|heartbeat|progress|question|subtask|finish)$/);
    if(req.method==="POST"&&workerRoute){
      const authorization=req.headers.authorization;
      if(!authorization?.startsWith("Bearer "))throw new HttpError(401,"Worker authentication required.");
      const data=await body(req);
      json(res,200,await jobs.workerRequest(workerRoute[1]!,authorization.slice(7),workerRoute[2]!,data));return;
    }
    let owner = req.headers.cookie?.split(";").map(v => v.trim()).find(v => v.startsWith("thea_client="))?.slice("thea_client=".length);
    if (req.method === "GET" && path === "/api/bootstrap") {
      if(req.headers["x-thea-timezone"])identity.setTimezone(req.headers["x-thea-timezone"]);
      const now = Date.now();
      for (const [id, client] of clients) if (now - client.touched > 12 * 3600_000) clients.delete(id);
      if (!owner || !clients.has(owner)) {
        if (clients.size >= 128) throw new HttpError(503, "Too many clients.");
        owner = randomBytes(32).toString("hex");
        clients.set(owner, { csrf: randomBytes(32).toString("hex"), touched: now });
      }
      const client = clients.get(owner)!; client.touched = now;
      res.setHeader("Set-Cookie", `thea_client=${owner}; Path=/; HttpOnly; SameSite=Strict${origin.startsWith("https:") ? "; Secure" : ""}`);
      json(res, 200, { csrf: client.csrf, snapshot: snapshot(), cursor: store.lastEventId(), version: options.version, api: API }); return;
    }
    if (path === "/health" && req.method === "GET") { json(res, brain?.health().state==="error"?503:200, health()); return; }
    if (path.startsWith("/api/")) {
      const client = owner && clients.get(owner);
      if (!client) throw new HttpError(401, "Reconnect to Thea.");
      client.touched = Date.now();
      if (req.method === "POST") {
        const token = req.headers["x-thea-csrf"];
        if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token) || !timingSafeEqual(Buffer.from(token), Buffer.from(client.csrf)))
          throw new HttpError(403, "Invalid request token.");
      }
      if (req.method === "GET" && path === "/api/events") {
        const query = new URL(req.url!, origin).searchParams;
        const cursor = req.headers["last-event-id"] ?? query.get("after");
        if (cursor && (typeof cursor !== "string" || !/^\d+$/.test(cursor) || !Number.isSafeInteger(Number(cursor)))) throw new HttpError(400, "Invalid event cursor.");
        res.writeHead(200, { "Content-Type": "text/event-stream", Connection: "keep-alive", "X-Accel-Buffering": "no" });
        res.flushHeaders();
        const send = (event: ServerEvent) => {
          if (res.destroyed || res.writableEnded) return;
          if (!res.write(`id: ${event.id}\nevent: update\ndata: ${JSON.stringify(event)}\n\n`)) res.destroy();
        };
        if (cursor !== null && cursor !== undefined) {
          let after = Number(cursor);
          for (;;) { const batch = store.events(after); for (const event of batch) send(event); if (batch.length < 1000 || res.destroyed) break; after = batch.at(-1)!.id; }
        } else res.write(`id: ${store.lastEventId()}\nevent: snapshot\ndata: ${JSON.stringify(snapshot())}\n\n`);
        listeners.add(send); streams.add(res);
        const heartbeat = setInterval(() => { if (!res.destroyed && !res.writableEnded) res.write(": heartbeat\n\n"); }, 15_000);
        res.on("close", () => { clearInterval(heartbeat); listeners.delete(send); streams.delete(res); });
        return;
      }
      if (req.method === "POST" && path === "/api/live/session") {
        const data = await body(req);
        if (typeof data.id !== "string" || !uuid.test(data.id) || typeof data.offer !== "string" || !data.offer.startsWith("v=0"))
          throw new HttpError(400, "Expected a connection ID and SDP offer.");
        const id = data.id, sessionOwner = owner!;
        res.once("close", () => { if (!res.writableFinished) void voice.close(id, sessionOwner).catch(() => {}); });
        const answer = await voice.open(id, sessionOwner, data.offer, data.meeting===true, {move:data.move===true,...(typeof data.device==="string"&&Object.hasOwn(DEVICES,data.device)?{device:data.device as Device}:{})});
        if (!res.destroyed) json(res, 200, { id, answer });
        return;
      }
      if(req.method==="POST"&&path==="/api/workers/stop"){if(!dispatcher)throw new HttpError(503,"Dispatcher not configured.");await supervisor?.stop();await dispatcher.stopAll();json(res,200,{ok:true});return;}
      if(req.method==="POST"&&path==="/api/workers/resume"){jobs.pause(false);await dispatcher?.tick();json(res,200,{ok:true});return;}
      if(req.method==="GET"&&path==="/api/autonomy"){json(res,200,{health:supervisor?.health(),runs:store.db.prepare("SELECT id,state,started,finished,response FROM autonomy_runs ORDER BY started DESC LIMIT 10").all(),decisions:store.db.prepare("SELECT * FROM decisions ORDER BY rowid DESC LIMIT 50").all()});return;}
      if(req.method==="POST"&&path==="/api/autonomy/pause"){await supervisor?.stop();json(res,200,{ok:true});return;}
      if(req.method==="POST"&&path==="/api/autonomy/resume"){supervisor?.resume();json(res,200,{ok:true});return;}
      // Only ever the newest signed release: nobody can choose another file or an older version.
      if(req.method==="GET"&&path==="/api/updates"){json(res,200,updates?updates.view():{version:options.version,api:API});return;}
      if(req.method==="POST"&&path.startsWith("/api/updates/")){
        if(!updates)throw new HttpError(409,"This copy does not know where updates come from.");
        const what=path.slice(13),data=await body(req) as {on?:unknown};
        if(what==="check")await updates.check();else if(what==="start")await updates.start();else if(what==="automatic")updates.automatic(data.on);else throw new HttpError(404,"Unknown API route.");
        json(res,200,updates.view());return;
      }
      if(req.method==="GET"&&path==="/api/releases"){json(res,200,{health:evolution?.health(),updates:evolution?.list()||[]});return;}
      const release=path.match(new RegExp("^/api/releases/([a-f0-9-]+)/approve$"));
      if(req.method==="POST"&&release){if(!evolution)throw new HttpError(503,"Self-updates are not configured.");const data=await body(req);try{json(res,200,evolution.approve(release[1]!,String(data.commit||""),"Approved the reviewed candidate in the Mac app.","owner"));}catch{throw new HttpError(409,"The update changed, is untested or the supervisor is unavailable.");}return;}
      if(path==="/api/settings"&&(req.method==="GET"||req.method==="POST")){if(!settings)throw new HttpError(503,"Settings are not available on this server.");if(req.method==="POST")await settings.update(await body(req));json(res,200,await settings.view());return;}
      if(req.method==="GET"&&path==="/api/whiteboard/sketch"){json(res,200,whiteboard.file());return;}
      if(path==="/api/whiteboard"&&(req.method==="GET"||req.method==="POST")){if(req.method==="POST"){const data=await body(req);if(data.on!==undefined)whiteboard.turn(data.on);if(data.clear===true)whiteboard.clear();}json(res,200,whiteboard.view());return;}
      if(req.method==="GET"&&path==="/api/style"){json(res,200,style.view());return;}
      if(req.method==="POST"&&path==="/api/style"){const data=await body(req);json(res,200,style.update({look:data.look,banner:data.banner}));return;}
      if(path.startsWith("/api/accounts")){
        if(!signIns||!settings)throw new HttpError(503,"Accounts cannot be changed on this server.");
        if(req.method==="GET"&&path==="/api/accounts"){json(res,200,await signIns.list());return;}
        if(req.method==="GET"&&path==="/api/accounts/sign-in"){json(res,200,{signIn:signIns.view()});return;}
        if(req.method==="POST"){
          const data=await body(req);
          if(path==="/api/accounts/sign-in"){json(res,200,{signIn:await signIns.start(data.provider,data.way)});return;}
          // A key or code goes straight to Pi, which keeps it. It is never logged or sent back.
          if(path==="/api/accounts/answer"){signIns.answer(data.id,data.value);json(res,200,{ok:true});return;}
          if(path==="/api/accounts/cancel"){signIns.cancel();json(res,200,{ok:true});return;}
          if(path==="/api/accounts/remove"){
            const now=settings.values(),other=(await signIns.list()).accounts.some(account=>account.id!==data.provider&&account.models>0),uses=(model:string)=>typeof data.provider==="string"&&model.startsWith(data.provider+"/");
            if(other&&(uses(now.brainModel)||now.workersEnabled&&uses(now.workerModel)))throw new HttpError(409,`Her ${uses(now.brainModel)?"brain uses":"workers use"} a model from this account. Choose another model first.`);
            await signIns.remove(data.provider);json(res,200,await signIns.list());return;
          }
        }
      }
      if(path.startsWith("/api/backup")){
        if(!backups)throw new HttpError(503,"Backups are not available on this server.");
        if(req.method==="GET"&&path==="/api/backup"){json(res,200,backups.view());return;}
        if(req.method==="POST"&&path==="/api/backup"){backups.turn((await body(req)).enabled);json(res,200,backups.view());return;}
        // The only time the recovery key leaves the server, and it is not kept here.
        if(req.method==="POST"&&path==="/api/backup/setup"){const key=await backups.setup((await body(req)).account);json(res,200,{...backups.view(),key});return;}
        if(req.method==="POST"&&path==="/api/backup/now"){await backups.now();json(res,200,backups.view());return;}
      }
      if(req.method==="GET"&&path==="/api/reminders"){json(res,200,{timezone:identity.view().timezone,reminders:schedules.list()});return;}
      if(req.method==="POST"&&path==="/api/reminders/cancel"){schedules.cancel((await body(req)).id,"owner");json(res,200,{ok:true});return;}
      if(req.method==="GET"&&path==="/api/checks"){json(res,200,{version:options.version,checks:await options.checks?.(health())||[]});return;}
      if(req.method==="GET"&&path==="/api/tailscale"){json(res,200,tunnel?.status()||{state:"off"});return;}
      if(req.method==="GET"&&path==="/api/identity"){json(res,200,identity.view());return;}
      if(req.method==="POST"&&path==="/api/identity"){const data=await body(req);if(data.name!==undefined)identity.setName(data.name);if(data.soul!==undefined)identity.setSoul(data.soul);json(res,200,identity.view());return;}
      if(req.method==="POST"&&path==="/api/memories"){const data=await body(req);if(data.forget!==undefined)identity.forget(data.forget);else identity.remember(data.text,data.kind,data.replaces);json(res,200,identity.view());return;}
      if(req.method==="GET"&&path==="/api/whatsapp"){json(res,200,await whatsapp?.status(new URL(req.url!,origin).searchParams.get("pair")==="1")||{enabled:false,state:"off"});return;}
      if(req.method==="POST"&&(path==="/api/whatsapp"||path==="/api/whatsapp/unlink")){
        if(!whatsapp)throw new HttpError(503,"WhatsApp needs the Pi brain, which is not connected.");
        if(path==="/api/whatsapp"){const data=await body(req);await whatsapp.configure({enabled:data.enabled,add:data.add,remove:data.remove});json(res,200,await whatsapp.status());return;}
        const signedOut=await whatsapp.unlink();json(res,200,{...await whatsapp.status(),signedOut});return;
      }
      if(req.method==="GET"&&path==="/api/announcements"){json(res,200,{health:voice.announcements.health(),announcements:store.db.prepare("SELECT id,kind,text,state,created,delivered FROM announcements ORDER BY id DESC LIMIT 50").all()});return;}
      if(req.method==="GET"&&path==="/api/jobs"){json(res,200,{jobs:jobs.list(),error:jobs.lastError});return;}
      if(req.method==="POST"&&path==="/api/jobs"){
        const data=await body(req);
        if(typeof data.title!=="string"||(typeof data.cwd!=="string"&&typeof data.repo!=="string")||typeof data.prompt!=="string"||typeof data.requestKey!=="string")throw new HttpError(400,"Expected job instructions and a request key.");
        json(res,201,await jobs.create({title:data.title,repo:typeof data.repo==="string"?data.repo:undefined,cwd:typeof data.cwd==="string"?data.cwd:undefined,useWorktree:data.useWorktree===true,prompt:data.prompt,requiresApproval:data.requiresApproval===true},"ui:"+data.requestKey));return;
      }
      const jobAction=path.match(/^\/api\/jobs\/([a-f0-9-]+)\/(answer|approve|cancel|retry)$/);
      if(req.method==="POST"&&jobAction){
        const id=jobAction[1]!,action=jobAction[2];const data=await body(req);
        if(action==="approve"&&typeof data.revision!=="number")throw new HttpError(400,"Review the current card before approving.");
        const job=action==="answer"?await jobs.answer(id,typeof data.answer==="string"?data.answer:"",false,typeof data.questionId==="string"?data.questionId:undefined):action==="approve"?await jobs.approve(id,typeof data.questionId==="string"?data.questionId:undefined,Number(data.revision)):action==="cancel"?await jobs.cancel(id):await jobs.retry(id);
        json(res,200,job);return;
      }
      if(req.method==="POST"&&path==="/api/message"){
        if(!brain)throw new HttpError(503,"The Pi brain is not connected.");
        const data=await body(req);
        if(typeof data.text!=="string"||!data.text.trim()||data.text.length>4000)throw new HttpError(400,"Expected a short message.");
        const key=randomBytes(16).toString("hex"),session="text:"+owner;
        const turn=store.turn(session,"user",key,data.text,true);publish({type:"turn",data:turn});
        const result=await brain.ask({id:session+":"+key,turns:[turn],text:data.text,mode:requestMode(data.text),progress:()=>{}});
        if(result.answer)publish({type:"turn",data:store.turn(session,"assistant",key,result.answer,true)});
        json(res,200,result);return;
      }
      if(req.method==="POST"&&path==="/api/brain/stop"){
        if(!brain)throw new HttpError(503,"The Pi brain is not connected.");
        json(res,200,await brain.ask({id:"stop:"+randomBytes(16).toString("hex"),text:"stop",turns:[],mode:"stop",progress:()=>{}}));return;
      }
      const dismiss=path.match(/^\/api\/approvals\/([a-f0-9-]+)\/dismiss$/);
      if(req.method==="POST"&&dismiss){approvals.dismiss(dismiss[1]!);json(res,200,{ok:true});return;}
      const action = path.match(/^\/api\/live\/session\/([a-f0-9-]+)\/(close|heartbeat|meeting)$/i);
      if (req.method === "POST" && action && uuid.test(action[1]!)) {
        if (action[2] === "close") await voice.close(action[1]!, owner!);
        else if (action[2] === "meeting") voice.setMeeting(action[1]!, owner!, (await body(req)).on===true);
        else {
          const activity=await body(req),sound=activity.sound as {owner?:unknown;ben?:unknown;others?:unknown;duration?:unknown}|undefined;
          const amount=(value:unknown)=>typeof value==="number"&&value>=0&&value<=10_000?value:undefined,mine=amount(sound?.owner??sound?.ben),others=amount(sound?.others),duration=amount(sound?.duration);
          json(res,200,{ok:true,...voice.heartbeat(action[1]!,owner!,{...(typeof activity.muted==="boolean"?{muted:activity.muted}:{}),inputActive:activity.inputActive===true,outputActive:activity.outputActive===true,...(mine!==undefined&&others!==undefined&&duration?{sound:{owner:mine,others,duration}}:{})})});return;
        }
        json(res, 200, { ok: true }); return;
      }
      throw new HttpError(404, "Unknown API route.");
    }
    throw new HttpError(404, "Not found.");
  }
  return { server, store, whiteboard, settings, identity, schedules, tunnel, voice, jobs, dispatcher, supervisor, whatsapp, evolution, async close() {updates?.stop();
    stopping = true; schedules.close(); await backups?.nightly.close(); await tunnel?.close(); evolution?.close(); await supervisor?.close(); await dispatcher?.close(); await whatsapp?.close(); await voice.shutdown(); await brain?.shutdown(); await jobs.close();
    if(proxy)await new Promise<void>(yes=>{proxy.close(()=>yes());proxy.closeAllConnections();});
    for (const stream of streams) stream.end();
    await new Promise<void>(resolve => { server.close(() => resolve()); server.closeAllConnections(); });
    store.close();
  } };
}
