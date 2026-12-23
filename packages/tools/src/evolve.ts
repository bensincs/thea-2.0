import {mkdirSync,readFileSync,readdirSync,writeFileSync,renameSync,existsSync} from "node:fs";
import {join,resolve} from "node:path";
import {pathToFileURL} from "node:url";
import {randomUUID} from "node:crypto";
import type {ExtensionFactory} from "@earendil-works/pi-coding-agent";
import type {Jobs} from "@thea/jobs";
import {Type} from "typebox";
import {redact} from "@thea/policy";
import type {ReleaseView} from "@thea/shared";
export const EVOLVE_TOOLS=["evolve_self","get_self_updates","release_self"] as const;
export interface EvolutionOptions {home:string;source:string;dbPath:string;port:number}
interface Record extends ReleaseView {worktree?:string;protected:unknown;app?:string;dbPath:string;port:number;source:string;base?:string}
export class Evolution {
 private timer?:ReturnType<typeof setInterval>;private seen=new Map<string,string>();
 private directory:string;
 constructor(private jobs:Jobs,readonly options:EvolutionOptions,private changed:(release:ReleaseView)=>void=()=>{}){this.directory=join(options.home,".local/releases/requests");}
 private path(id:string){if(!/^[a-f0-9-]{36}$/.test(id))throw Error("Invalid update ID.");return join(this.directory,id+".json");}
 private read(id:string):Record{return JSON.parse(readFileSync(this.path(id),"utf8"));}
 private write(record:Record){mkdirSync(this.directory,{recursive:true,mode:0o700});record.updated=Date.now();const temp=this.path(record.id)+"."+randomUUID()+".tmp";writeFileSync(temp,JSON.stringify(record,null,2),{mode:0o600});renameSync(temp,this.path(record.id));}
 private view(record:Record):ReleaseView{const{id,goal,state,created,updated,commit,diff,tests,trial,approvedBy,reason,error,outcome,jobId}=record;return{id,goal,state,created,updated,commit,diff,tests,trial,approvedBy,reason,error,outcome,jobId};}
 list():ReleaseView[]{if(!existsSync(this.directory))return[];return readdirSync(this.directory).filter(file=>/^[a-f0-9-]{36}\.json$/.test(file)).map(file=>this.view(this.read(file.slice(0,-5)))).sort((a,b)=>b.created-a.created).slice(0,40);}
 health(){try{const heartbeat=JSON.parse(readFileSync(join(this.options.home,".local/releases/heartbeat.json"),"utf8"));return{enabled:true,supervised:Date.now()-heartbeat.time<5000};}catch{return{enabled:true,supervised:false};}}
 async create(goal:string,key:string){
  if(!this.health().supervised)throw Error("The self-update supervisor is not running. No worker was started.");
  if(!goal.trim()||goal.length>8000)throw Error("Describe a small self-update in at most 8000 characters.");
  const control=pathToFileURL(join(this.options.home,".local/releases/control/index.mjs")).href;
  const api=await import(control);
  const protectedFiles=await api.fingerprint(this.options.source),base=(await api.git(this.options.source,"rev-parse","HEAD")).trim();
  const job=await this.jobs.create({title:"Self-update: "+redact(goal).slice(0,150),cwd:resolve(this.options.source),useWorktree:true,prompt:`Change Thea herself. Work only in your supplied worktree, never the running source or release. Read .pi/skills/self-evolve/SKILL.md first.\n\nRequested change:\n${goal}\n\nIf the initial worktree is dirty from the source snapshot, commit that baseline separately before making this change. Preserve pre-existing source. Keep protected paths unchanged: supervisor/, deploy/, .github/, packages/policy/, packages/db/, packages/tools/src/evolve.ts, AGENTS.md, .pi/skills/self-evolve/, credentials and validation scripts. Run yarn check, commit the finished change and call finish_job with files, tests, dependencies and rollback notes. Do not release, restart, merge or push. The external supervisor independently validates and trials your committed work.`},"evolve:"+key);
  if(existsSync(this.path(job.id)))return this.view(this.read(job.id));
  const record:Record={id:job.id,jobId:job.id,goal:redact(goal.trim()),state:"coding",created:Date.now(),protected:protectedFiles,base,source:this.options.source,dbPath:this.options.dbPath,port:this.options.port};this.write(record);this.tick();return this.view(record);
 }
 approve(id:string,commit:string,reason:string,actor="thea"){
  const record=this.read(id);if(record.state!=="ready"||record.commit!==commit||!record.tests?.passed||!record.trial?.passed)throw Error("Review the current tested commit before release.");
  if(!this.health().supervised)throw Error("Release supervisor is not running.");if(!reason.trim()||reason.length>2000)throw Error("Record a short release decision.");
  record.approvedBy=actor;record.reason=redact(reason);record.state="approved";this.write(record);this.tick();return this.view(record);
 }
 tick(){
  for(const view of this.list()){
   let record=this.read(view.id);
   if(record.state==="coding"&&record.jobId){
    const job=this.jobs.get(record.jobId);
    if(job.state==="done"){
     const run=this.jobs.runs(false).filter(run=>run.jobId===job.id).sort((a,b)=>b.attempt-a.attempt)[0];
     if(!run?.worktree){record.state="failed";record.error="Self-update finished without a retained isolated worktree.";}else{record.worktree=run.worktree;record.state="queued";}
     this.write(record);
    }else if(job.state==="cancelled"||job.state==="failed"){record.state=job.state;record.error=job.error;this.write(record);}
   }
   const signature=JSON.stringify(this.view(record));if(this.seen.get(record.id)!==signature){this.changed(this.view(record));this.seen.set(record.id,signature);}
  }
 }
 start(){this.tick();this.timer=setInterval(()=>{try{this.tick();}catch{/* Leave durable records untouched for inspection. */}},1000);this.timer.unref();}
 close(){clearInterval(this.timer);}
}
export const evolutionTools=(evolution:Evolution):ExtensionFactory=>pi=>{
 const result=(value:unknown)=>({content:[{type:"text" as const,text:JSON.stringify(value)}],details:{}});
 pi.registerTool({name:"evolve_self",label:"Evolve Thea",description:"Implement an explicitly assigned change to Thea in an isolated normal Pi worker. The brain stays available. A supervisor independently checks tests, protected paths and trial startup; this does not release or restart.",parameters:Type.Object({goal:Type.String({minLength:1,maxLength:8000})}),async execute(call,p){return result(await evolution.create(p.goal,call));}});
 pi.registerTool({name:"get_self_updates",label:"Read self-updates",description:"Read self-update stages, candidate commit, diff summary, independent tests/trial, release decisions and rollback outcomes.",parameters:Type.Object({}),async execute(){return result({health:evolution.health(),updates:evolution.list()});}});
 pi.registerTool({name:"release_self",label:"Release self-update",description:"Exercise Thea's delegated operational authority to approve the exact independently tested self-update commit. Only use for your owner's assigned change after reading get_self_updates. The supervisor waits for a quiet moment, backs up SQLite and rolls back failed startup. Protected changes require operator release; never bypass a refusal.",parameters:Type.Object({id:Type.String(),commit:Type.String(),reason:Type.String({minLength:1,maxLength:2000})}),async execute(_call,p){return result(evolution.approve(p.id,p.commit,p.reason));}});
};
