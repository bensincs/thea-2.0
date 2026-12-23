import {mkdir,writeFile,realpath,stat} from "node:fs/promises";import {resolve,join} from "node:path";
import {Rex,type WorkerRef} from "@thea/rex";import type {Jobs,Run} from "./index.js";import {makeWorktree} from "./worktree.js";
export interface DispatcherConfig {root:string;workerExtension:string;model:string;thinking:string;serverUrl:string;limit?:number;enabled?:boolean}
export class Dispatcher {
 private timer?:ReturnType<typeof setInterval>;private follow?:()=>void;private ticking?:Promise<void>;private stopped=true;
 constructor(private jobs:Jobs,private config:DispatcherConfig,private rex=new Rex()){
  jobs.onCancel=async job=>{const run=jobs.runs(false).filter(r=>r.jobId===job.id).sort((a,b)=>b.attempt-a.attempt)[0];if(!run)return;this.jobs.updateRun(run.jobId,run.attempt,{phase:"stop_pending"});const ref=run.sessionId&&run.blockId?run as WorkerRef:run.label?await this.rex.find(run.label):undefined;if(ref)await this.rex.stop(ref);this.jobs.updateRun(run.jobId,run.attempt,{phase:"ended"});};
 }
 /** New workers use this; running ones carry on as they are. */
 configure(change:Pick<DispatcherConfig,"model"|"thinking"|"limit"|"enabled">){this.config={...this.config,...change};void this.tick();}
 enabled(){return this.config.enabled!==false&&!!this.config.model;}
 model(){return this.config.model;}
 start(){
  this.stopped=false;
  this.follow=this.rex.events((ref,name,state)=>{
   const run=this.jobs.runs().find(r=>r.sessionId===ref.sessionId&&r.blockId===ref.blockId);if(!run)return;
   if(name==="program_status_changed"&&state==="working")this.jobs.updateRun(run.jobId,run.attempt,{startedWork:true});
   if(name==="program_status_changed"&&["idle","done","error"].includes(state||"")&&run.promptSent&&run.startedWork){
    const job=this.jobs.get(run.jobId);if(["starting","running"].includes(job.state))this.jobs.question(job.id,"Worker is idle without finish_job. Open its Rex session to inspect or continue it.");
   }
  });
  this.timer=setInterval(()=>{void this.tick();},2000);this.timer.unref();void this.tick();
 }
 tick():Promise<void>{
  if(this.stopped)return Promise.resolve();if(this.ticking)return this.ticking;
  this.ticking=this.cycle().catch(()=>{this.jobs.lastError="Dispatcher check failed; existing worker state is retained.";}).finally(()=>{this.ticking=undefined;});return this.ticking;
 }
 private async cycle(){
  for(const run of this.jobs.runs(false).filter(r=>r.phase==="stop_pending")){const ref=run.sessionId&&run.blockId?run as WorkerRef:run.label?await this.rex.find(run.label):undefined;if(ref&&await this.rex.alive(ref))await this.rex.stop(ref);this.jobs.updateRun(run.jobId,run.attempt,{phase:"ended"});}
  for(let run of this.jobs.runs()){
   if(!run.sessionId&&run.label){
    const recovered=await this.rex.find(run.label);
    if(recovered)run=this.jobs.updateRun(run.jobId,run.attempt,recovered);
   }
   if(!run.sessionId||!run.blockId){
    if(Date.now()-run.lastReport>90000&&this.jobs.get(run.jobId).state==="starting")this.jobs.transition(run.jobId,"needs_you","Worker start was interrupted. Inspect Rex; no replacement was spawned.");
    continue;
   }
   if(!await this.rex.alive(run as WorkerRef)){
    if(["starting","running","needs_you"].includes(this.jobs.get(run.jobId).state)){this.jobs.endRun(run.jobId);this.jobs.transition(run.jobId,"failed","Worker exited without finish_job. Inspect the retained branch before retrying.");}
    continue;
   }
   if(run.booted&&!run.promptSent)await this.deliver(run);
   if(Date.now()-run.lastReport>60000&&["starting","running"].includes(this.jobs.get(run.jobId).state))this.jobs.question(run.jobId,"No worker heartbeat for a minute. Inspect Rex before retrying.");
  }
  await this.jobs.reconcile();
  if(this.jobs.paused()||this.jobs.lastError||!this.enabled())return;
  for(;;){
   const claim=this.jobs.claim(this.config.limit||2);if(!claim)break;
   try{
    const base=resolve(this.config.root,claim.job.id,String(claim.run.attempt));await mkdir(base,{recursive:true,mode:0o700});
    const requested=claim.job.cwd||this.jobs.repos[claim.job.repo];if(!requested)throw new Error("Task working directory is missing.");
    const source=await realpath(requested);if(!(await stat(source)).isDirectory())throw new Error("Task cwd is not a directory.");
    let cwd=source,worktree:string|undefined,branch:string|undefined;
    const label="thea-job-"+claim.job.id+"-a"+claim.run.attempt,file=join(base,"worker.json");
    if(claim.job.useWorktree){
      worktree=join(base,"worktree");branch="thea/"+claim.job.id+"/a"+claim.run.attempt;
      this.jobs.updateRun(claim.job.id,claim.run.attempt,{cwd:worktree,worktree,branch,label,configPath:file});
      await makeWorktree(source,worktree,branch,claim.previous);cwd=worktree;
    }
    this.jobs.updateRun(claim.job.id,claim.run.attempt,{cwd,worktree,branch,label,configPath:file});
    await writeFile(file,JSON.stringify({jobId:claim.job.id,attempt:claim.run.attempt,token:claim.token,serverUrl:this.config.serverUrl,model:this.config.model,cwd,worktree}),{mode:0o600});
    const ref=await this.rex.start({label,cwd,model:this.config.model,thinking:this.config.thinking,extension:this.config.workerExtension,config:file});
    this.jobs.updateRun(claim.job.id,claim.run.attempt,ref);
   }catch{
    // Do not retry an uncertain Rex start: it may have created a real terminal.
    this.jobs.transition(claim.job.id,"needs_you","Could not start in the task directory or confirm worker startup. Inspect the task cwd and Rex; no replacement was spawned.");
   }
  }
  await this.jobs.reconcile();
 }
 private async deliver(run:Run){
  const job=this.jobs.get(run.jobId);
  this.jobs.updateRun(run.jobId,run.attempt,{promptSent:true,startedWork:false});
  try{
   await this.rex.send(run as WorkerRef,`Thea job ${job.id}, attempt ${run.attempt}. Task directory: ${run.cwd||run.worktree||job.cwd}.\n${run.worktree?"A separate worktree was requested at "+run.worktree+" on branch "+run.branch+".":"No worktree was pre-created. Work in the task directory directly, or create a worktree yourself if useful."}\n\n${job.prompt}\n\nYou are an autonomous coding agent in an interactive Pi session. Use your normal tools to inspect, edit, build, test and commit. Thea is your orchestrator and has her owner's delegated operational authority, including approvals. Respect her decisions within the job and any explicit constraints from her owner. Report progress with report_status, including a new cwd/worktree/branch if you choose one; ask questions with ask_thea. Only call finish_job after verifying the result. Going idle is not job completion. Do not assume a task is in Thea's repository or that a worktree is mandatory. If dependencies are needed, use the task repository's own package manager. ${run.worktree?"This worktree includes the source checkout's pre-existing non-ignored changes; distinguish them from your own edits.":""}`);
   const current=this.jobs.get(run.jobId);if(["starting","needs_you"].includes(current.state))this.jobs.transition(run.jobId,"running","Interactive Pi worker is running in Rex.");
  }catch{this.jobs.transition(run.jobId,"needs_you","Prompt delivery is uncertain. Open the recorded Rex session; the prompt will not be sent twice.");}
 }
 async stopAll(){this.jobs.pause(true);for(const run of this.jobs.runs())await this.jobs.cancel(run.jobId);}
 async close(){this.stopped=true;clearInterval(this.timer);this.follow?.();await this.ticking;}
}
