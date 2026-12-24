import {execFile,spawn} from "node:child_process";import {promisify} from "node:util";
const exec=promisify(execFile);
export interface WorkerRef {sessionId:string;blockId:string}
function blockIds(session:{windows?:{layers?:{blocks?:{block_id:string}[]}[]}[]}){return session.windows?.flatMap(w=>w.layers?.flatMap(l=>l.blocks?.map(b=>b.block_id)||[])||[])||[];}
export class Rex {
 async command(...args:string[]){const result=await exec("rex",["--autostart=false",...args],{timeout:15000,maxBuffer:2*1024*1024});return result.stdout;}
 async start(options:{label:string;cwd:string;model:string;thinking:string;extension:string;config:string}):Promise<WorkerRef>{
  const pi=process.env.THEA_PI||(await exec("which",["pi"])).stdout.trim();
  const data=JSON.parse(await this.command("new",options.label,"--cwd",options.cwd,"--shell=none","--env","PATH","--env","THEA_WORKER_CONFIG="+options.config,"--json","--",pi,"--approve","--provider","github-copilot","--model",options.model,"--thinking",options.thinking,"--extension",options.extension,"--tools","+report_status,+ask_thea,+ask_ben,+create_subtask,+finish_job"));
  const sessionId=data.session_id,blockId=data.initial_windows?.[0]?.block_ids?.[0];
  if(typeof sessionId!=="string"||typeof blockId!=="string"||blockId===process.env.REX_BLOCK)throw new Error("Rex returned invalid worker IDs.");
  return{sessionId,blockId};
 }
 async validate(ref:WorkerRef){
  const session=JSON.parse(await this.command("session","inspect",ref.sessionId,"--json"));
  if(!blockIds(session).includes(ref.blockId)||ref.blockId===process.env.REX_BLOCK)throw new Error("Stored worker block is not in its session.");
  return session;
 }
 async send(ref:WorkerRef,text:string){await this.validate(ref);await this.command("send","-s",ref.sessionId,"-b",ref.blockId,"--submit",text);}
 async stop(ref:WorkerRef){const session=await this.validate(ref);if(blockIds(session).some(id=>id!==ref.blockId))await this.command("block","close","-s",ref.sessionId,ref.blockId);else await this.command("kill",ref.sessionId);}
 async alive(ref:WorkerRef){
  const list=JSON.parse(await this.command("ls","--json")) as {sessions:{session_id:string}[]};
  if(!list.sessions.some(s=>s.session_id===ref.sessionId))return false;
  await this.validate(ref);const process=JSON.parse(await this.command("block","call","-s",ref.sessionId,"-b",ref.blockId,"process"));return !!process.child;
 }
 async find(label:string):Promise<WorkerRef|undefined>{
  const all=JSON.parse(await this.command("ls","--json")) as {sessions:{session_id:string;label:string}[]};
  const matches=all.sessions.filter(s=>s.label===label);if(matches.length!==1)return;
  const session=JSON.parse(await this.command("session","inspect",matches[0]!.session_id,"--json"));
  const ids:string[]=[];for(const window of session.windows||[])for(const layer of window.layers||[])for(const block of layer.blocks||[])if(block.creator_name==="com.superlogical.terminal")ids.push(block.block_id);
  if(ids.length===1)return{sessionId:matches[0]!.session_id,blockId:ids[0]!};
 }
 events(handler:(ref:Partial<WorkerRef>,name:string,state?:string)=>void){
  const child=spawn("rex",["--autostart=false","events","--all","--json"],{stdio:["ignore","pipe","ignore"]});let pending="";
  child.on("error",()=>{});
  child.stdout.on("data",data=>{pending+=data.toString();if(pending.length>2*1024*1024)pending="";const lines=pending.split("\n");pending=lines.pop()||"";
   for(const line of lines)try{const root=JSON.parse(line);if(root.type!=="session_event")continue;const event=root.payload.event;if(event.type!=="block_event")continue;handler({sessionId:root.payload.session_id,blockId:event.payload.block_id},event.payload.name,event.payload.payload?.record?.state);}catch{}
  });
  return()=>{child.kill("SIGTERM");};
 }
}
