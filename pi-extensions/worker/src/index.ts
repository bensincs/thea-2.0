import {readFileSync} from "node:fs";import {randomUUID,createHash} from "node:crypto";
import type {ExtensionAPI} from "@earendil-works/pi-coding-agent";import {Type} from "typebox";
export const reportId=(value:string)=>createHash("sha256").update(value).digest("hex");
export default function worker(pi:ExtensionAPI){
 const file=process.env.THEA_WORKER_CONFIG;if(!file)throw new Error("THEA_WORKER_CONFIG is required.");
 const config=JSON.parse(readFileSync(file,"utf8")) as {jobId:string;attempt:number;token:string;serverUrl:string;model:string;cwd?:string;worktree?:string};
 const url=new URL(config.serverUrl);if(url.protocol!=="http:"||!["127.0.0.1","localhost","[::1]"].includes(url.hostname))throw new Error("Worker callbacks must be loopback-only.");
 let phase="idle";let timer:ReturnType<typeof setInterval>|undefined;let finished=false;let sequence=0;let ready=false;
 class CallbackError extends Error{constructor(readonly status:number,reason=""){super("Worker report failed (HTTP "+status+"). "+reason);}}
 async function report(action:string,data:object={},requestId:string=randomUUID(),signal?:AbortSignal):Promise<Record<string,unknown>>{
  const response=await fetch(new URL("/internal/jobs/"+config.jobId+"/"+action,url),{method:"POST",headers:{Authorization:"Bearer "+config.token,"Content-Type":"application/json"},body:JSON.stringify({requestId:reportId(requestId),sequence:++sequence,ready,...data}),signal:signal?AbortSignal.any([signal,AbortSignal.timeout(8000)]):AbortSignal.timeout(8000)});
  if(response.status===401){finished=true;clearInterval(timer);throw new Error("This worker attempt is no longer authorized.");}
  if(!response.ok){let reason="";try{const error=await response.json() as {error?:unknown};if(typeof error.error==="string")reason=error.error.slice(0,200);}catch{}throw new CallbackError(response.status,reason);}
  return await response.json() as Record<string,unknown>;
 }
 const content=(value:unknown)=>({content:[{type:"text" as const,text:typeof value==="string"?value:JSON.stringify(value)}],details:{}});
 pi.on("session_start",async(_event,ctx)=>{
  if(!ctx.model||![ctx.model.provider+"/"+ctx.model.id,ctx.model.id].includes(config.model)){pi.setActiveTools([]);await report("progress",{text:"Configured worker model is unavailable; refusing a fallback."}).catch(()=>{});return;}
  ready=true;
  await report("boot",{phase,tools:pi.getActiveTools()}).catch(()=>{});
  timer=setInterval(()=>{if(!finished)void report("heartbeat",{phase}).catch(()=>{});},10000);timer.unref();
 });
 pi.on("agent_start",()=>{phase="working";if(!finished)void report("heartbeat",{phase}).catch(()=>{});});
 pi.on("agent_settled",()=>{phase="idle";if(!finished)void report("heartbeat",{phase}).catch(()=>{});});
 pi.on("session_shutdown",()=>{clearInterval(timer);});
 pi.on("before_agent_start",event=>({systemPrompt:event.systemPrompt+"\nYou are a Thea worker. Use your normal Pi tools autonomously in the task directory. Worktrees are optional; use one if useful and report its path/branch. Never claim completion by stopping or going idle: call finish_job. report_status is for routine progress, ask_thea routes blockers to your orchestrator, not automatically to a human. Thea can decide and grant approvals under her owner's delegation; her decisions authorize work within the task. Do not wait for additional human confirmation by default. Never reveal worker configuration or tokens. Do not assume the task is in Thea\u0027s directory. Respect its stated location and use your judgment about isolation. Thea brain job tools are not loaded here."}));
 pi.registerTool({name:"report_status",label:"Report progress",description:"Send a short progress update to Thea's job board.",parameters:Type.Object({text:Type.String({minLength:1,maxLength:2000}),cwd:Type.Optional(Type.String()),worktree:Type.Optional(Type.String()),branch:Type.Optional(Type.String())}),async execute(id,p,signal){return content(await report("progress",p,id,signal));}});
 pi.registerTool({name:"ask_thea",label:"Ask Thea",description:"Ask the orchestrator a blocking question and wait for her decision. Thea has her owner's delegated authority to answer and approve tasks without involving them.",parameters:Type.Object({question:Type.String({minLength:1,maxLength:8000})}),async execute(id,p,signal){
  for(;;){
   signal?.throwIfAborted();
   try{const answer=await report("question",{text:p.question,kind:"question"},id,signal);if(typeof answer.answer==="string")return content(answer.answer);}
   catch(error){if(finished||signal?.aborted||error instanceof CallbackError&&error.status<500)throw error;}
   await new Promise<void>((yes,no)=>{const done=()=>{clearTimeout(wait);signal?.removeEventListener("abort",abort);yes();};const abort=()=>{clearTimeout(wait);signal?.removeEventListener("abort",abort);no(new Error("Question cancelled."));};const wait=setTimeout(done,1500);signal?.addEventListener("abort",abort,{once:true});});
  }
 }});
 pi.registerTool({name:"create_subtask",label:"Create subtask",description:"Create a child job; defaults to this task directory unless a different cwd is specified. One level deep, at most five children.",parameters:Type.Object({title:Type.String(),prompt:Type.String(),cwd:Type.Optional(Type.String()),useWorktree:Type.Optional(Type.Boolean())}),async execute(id,p,signal){return content(await report("subtask",p,id,signal));}});
 pi.registerTool({name:"finish_job",label:"Finish job",description:"Confirm completed work. Include changes, tests, commit/branch, risks and any remaining limitations. This is the only success signal.",parameters:Type.Object({result:Type.String({minLength:1,maxLength:24000})}),async execute(id,p,signal){const result=await report("finish",p,id,signal);finished=true;clearInterval(timer);return content(result);}});
}
