import { randomUUID, randomBytes, createHash, timingSafeEqual } from "node:crypto";
import {statSync} from "node:fs";
import {isAbsolute,resolve} from "node:path";
import type { Store } from "@thea/db";
import { redact } from "@thea/policy";
import { jobColumn, type Job, type JobState } from "@thea/shared";
import { taskJobId, taskPrompt, type Board } from "@thea/vikunja";

export {Dispatcher,type DispatcherConfig} from "./dispatcher.js";
export function approvalRevision(job:Job){return createHash("sha256").update(JSON.stringify({id:job.id,state:job.state,title:job.title,repo:job.repo,cwd:job.cwd,useWorktree:job.useWorktree,prompt:job.prompt,approvalRequired:job.approvalRequired,question:job.question})).digest("hex");}
export class JobError extends Error {constructor(message:string,readonly status=409){super(message);}}
const transitions:Record<JobState,JobState[]>={
 ready:["starting","needs_you","failed","cancelled"],starting:["running","needs_you","done","failed","cancelled"],
 running:["needs_you","done","failed","cancelled"],needs_you:["ready","running","done","failed","cancelled"],
 failed:["ready","cancelled"],done:[],cancelled:[],
};
export interface Run {jobId:string;attempt:number;sessionId?:string;blockId?:string;cwd?:string;worktree?:string;branch?:string;label?:string;booted?:boolean;promptSent?:boolean;startedWork?:boolean;lastReport:number;phase?:string;configPath?:string;tools?:string[];sequence?:number}
export class Jobs {
 private syncTask?:Promise<void>;private resync=false;private timer?:ReturnType<typeof setInterval>;private closed=false;
 lastError?:string; onAnswer?:(job:Job,answer:string)=>Promise<void>;onCancel?:(job:Job)=>Promise<void>;
 constructor(readonly store:Store,readonly board:Board|undefined,readonly repos:Record<string,string>,private changed:(job:Job)=>void=()=>{}) {
  store.db.exec("UPDATE jobs SET board_status='uncertain' WHERE board_status='creating'");
 }
 list():Job[]{return this.store.db.prepare("SELECT data FROM jobs ORDER BY rowid DESC").all().map(row=>JSON.parse(String(row.data)) as Job);}
 get(id:string):Job{const row=this.store.db.prepare("SELECT data FROM jobs WHERE id=?").get(id);if(!row)throw new JobError("Unknown job.",404);return JSON.parse(String(row.data));}
 private save(job:Job,dirty=true){job.updated=Date.now();this.store.transaction(()=>{this.store.db.prepare("UPDATE jobs SET task_id=?,state=?,data=?,dirty=MAX(dirty,?) WHERE id=?").run(job.taskId,job.state,JSON.stringify(job),Number(dirty),job.id);this.store.autonomousEvent("job",job.id,job);});this.changed(job);return job;}
 transition(id:string,state:JobState,update:string){
  const job=this.get(id);
  if(job.state!==state&&!transitions[job.state].includes(state))throw new JobError("Invalid job transition "+job.state+" -> "+state);
  job.state=state;job.update=redact(update).slice(0,2000);return this.save(job);
 }
 async create(input:{title:string;repo?:string;cwd?:string;useWorktree?:boolean;prompt:string;requiresApproval?:boolean;parentId?:string},key:string):Promise<Job>{
  if(!this.board)throw new JobError("The job board is not configured.",503);
  const old=this.store.db.prepare("SELECT id FROM jobs WHERE request_key=?").get(key);if(old)return this.get(String(old.id));
  const cwd=input.cwd||(input.repo?this.repos[input.repo]:undefined);
  if(!cwd||!isAbsolute(cwd))throw new JobError("Specify the task\u0027s absolute cwd (or a configured legacy repo alias).",400);
  if(input.cwd){try{if(!statSync(cwd).isDirectory())throw new Error();}catch{throw new JobError("Task cwd must be an existing directory.",400);}}
  if(!input.title.trim()||input.title.length>200||!input.prompt.trim()||input.prompt.length>24000)throw new JobError("Invalid job title or instructions.",400);
  if(input.parentId){
   const parent=this.get(input.parentId);
   if(parent.parentId||["done","failed","cancelled"].includes(parent.state))throw new JobError("Subtasks are limited to one level under an active parent.");
   if(this.list().filter(j=>j.parentId===input.parentId).length>=5)throw new JobError("At most five subtasks per job.");
  }
  const job:Job={id:randomUUID(),title:redact(input.title),repo:input.repo||resolve(cwd),cwd:resolve(cwd),useWorktree:input.useWorktree===true,prompt:redact(input.prompt),state:input.requiresApproval?"needs_you":"ready",taskId:null,updated:Date.now(),update:input.requiresApproval?"Awaiting explicit approval before dispatch.":"Queued for the board.",approvalRequired:!!input.requiresApproval,...input.parentId?{parentId:input.parentId}:{}};
  this.store.transaction(()=>{this.store.db.prepare("INSERT INTO jobs(id,state,data,request_key) VALUES(?,?,?,?)").run(job.id,job.state,JSON.stringify(job),key);this.store.autonomousEvent("job",job.id,job);});this.changed(job);
  await this.reconcile();return this.get(job.id);
 }
 async approve(id:string,questionId?:string,revision?:number|string,actor="owner",reason="",workspace?:{cwd?:string;useWorktree?:boolean}){
  const job=this.get(id);
  if(revision!==undefined&&(typeof revision==="string"?revision!==approvalRevision(job):revision!==job.updated))throw new JobError("The card changed. Review it again before approving.");
  if(questionId!==undefined&&questionId!==job.question?.id)throw new JobError("The question changed. Review it again.");
  if(job.question?.kind==="approval"&&!job.question.answer&&!questionId)throw new JobError("Identify the exact approval question.",400);
  if(job.state!=="needs_you"||!job.approvalRequired&&!(job.question?.kind==="approval"&&!job.question.answer))throw new JobError("No approval is pending.");
  if(workspace?.cwd){if(!isAbsolute(workspace.cwd))throw new JobError("Task cwd must be absolute.",400);try{if(!statSync(workspace.cwd).isDirectory())throw new Error();}catch{throw new JobError("Task cwd must be an existing directory.",400);}job.cwd=resolve(workspace.cwd);}
  if(workspace?.useWorktree!==undefined)job.useWorktree=workspace.useWorktree;
  if(!job.cwd)throw new JobError("Specify cwd when approving this imported task.",400);
  this.store.decision(actor,id,"approve_job",{questionId,revision,reason:redact(reason),cwd:job.cwd,useWorktree:job.useWorktree});
  if(job.approvalRequired){job.approvalRequired=false;this.save(job);this.transition(id,"ready","Approved for repository work.");}
  else if(job.question?.kind==="approval")return this.answer(id,"Approved",true,questionId,actor);
  else throw new JobError("No approval is pending.");
  await this.reconcile();return this.get(id);
 }
 async answer(id:string,answer:string,approved=false,questionId?:string,actor="owner"){
  if(!answer.trim()||answer.length>8000)throw new JobError("Expected a short answer.",400);
  const job=this.get(id);if(!job.question||job.state!=="needs_you")throw new JobError("This job has no open question.");
  if(questionId!==undefined&&questionId!==job.question.id)throw new JobError("The question changed. Answer the current question.");
  if(job.question.kind==="approval"&&!approved)throw new JobError("Use approve_job or the explicit Approve action for this decision.");
  this.store.db.prepare("UPDATE questions SET answer=?,approved=? WHERE id=? AND answer IS NULL").run(redact(answer),Number(approved),job.question.id);
  this.store.decision(actor,id,"answer_job",{questionId:job.question.id,answer:redact(answer)});
  job.question.answer=redact(answer);this.save(job);this.transition(id,job.run?"running":"ready",(actor==="thea"?"Thea":"You")+" answered the question.");
  await this.onAnswer?.(this.get(id),answer);await this.reconcile();return this.get(id);
 }
 async cancel(id:string,actor="owner"){
  if(this.get(id).state==="cancelled")return this.get(id);
  this.store.decision(actor,id,"cancel_job");
  const job=this.transition(id,"cancelled","Cancelled. Task files and any worktree are retained for inspection.");this.endRun(id);
  try{await this.onCancel?.(job);}finally{for(const child of this.list().filter(j=>j.parentId===id&&!["done","cancelled"].includes(j.state)))await this.cancel(child.id,actor);}
  await this.reconcile();return this.get(id);
 }
 async retry(id:string,actor="owner",maxAttempts?:number){
  const job=this.get(id);if(job.state!=="failed")throw new JobError("Only failed jobs can be retried.");
  if(maxAttempts!==undefined&&this.runs(false).filter(run=>run.jobId===id).length>=maxAttempts)throw new JobError("Automatic retry limit reached. Inspect and change the plan instead of repeating it.");
  this.store.decision(actor,id,"retry_job");
  this.transition(id,"ready","Retry requested; a new attempt will use a new worker token.");await this.reconcile();return this.get(id);
 }
 question(id:string,text:string,kind:"question"|"approval"="question",key:string=randomUUID()){
  const job=this.get(id);if(!["starting","running","needs_you"].includes(job.state))throw new JobError("Job is not active.");
  const existing=this.store.db.prepare("SELECT * FROM questions WHERE id=? AND job_id=?").get(key,id);
  if(existing)return {id:key,text:String(existing.question),kind:String(existing.kind),answer:existing.answer,approved:!!existing.approved};
  if(job.question&&!job.question.answer)throw new JobError("Answer the existing question first.");
  const question={id:key,text:redact(text).slice(0,8000),kind};
  this.store.db.prepare("INSERT INTO questions(id,job_id,kind,question) VALUES(?,?,?,?)").run(key,id,kind,question.text);
  job.question=question;this.save(job);this.transition(id,"needs_you",kind==="approval"?"A worker command needs approval.":"The worker needs an answer.");return question;
 }
 paused(){return this.store.db.prepare("SELECT value FROM settings WHERE key='dispatch_paused'").get()?.value==="1";}
 pause(value:boolean){this.store.db.prepare("INSERT INTO settings VALUES('dispatch_paused',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(value?"1":"0");}
 runs(activeOnly=true):Run[]{return this.store.db.prepare("SELECT data FROM runs"+(activeOnly?" WHERE active=1":"")).all().map(row=>JSON.parse(String(row.data)) as Run);}
 run(id:string,attempt:number){const row=this.store.db.prepare("SELECT data FROM runs WHERE job_id=? AND attempt=?").get(id,attempt);if(!row)throw new JobError("Unknown attempt.",404);return JSON.parse(String(row.data)) as Run;}
 updateRun(id:string,attempt:number,changes:Partial<Run>){
  const run={...this.run(id,attempt),...changes,jobId:id,attempt};
  this.store.db.prepare("UPDATE runs SET data=? WHERE job_id=? AND attempt=?").run(JSON.stringify(run),id,attempt);
  const job=this.get(id);if(job.run?.attempt===attempt){job.run={attempt,sessionId:run.sessionId,blockId:run.blockId,cwd:run.cwd,worktree:run.worktree,branch:run.branch,sessionName:run.label};this.save(job,false);}return run;
 }
 claim(limit=2):{job:Job;run:Run;token:string;previous?:Run}|undefined{
  if(this.paused())return;
  this.store.db.exec("BEGIN IMMEDIATE");
  try{
   const count=Number(this.store.db.prepare("SELECT count(*) AS n FROM runs WHERE active=1").get()!.n);
   const job=this.list().reverse().find(j=>j.state==="ready"&&j.taskId&&!j.approvalRequired);
   if(count>=limit||!job){this.store.db.exec("COMMIT");return;}
   const prior=this.runs(false).filter(r=>r.jobId===job.id).sort((a,b)=>b.attempt-a.attempt)[0];
   const attempt=(prior?.attempt||0)+1,token=randomBytes(32).toString("hex");
   const run:Run={jobId:job.id,attempt,lastReport:Date.now()};
   this.store.db.prepare("INSERT INTO runs VALUES(?,?,?,?,?)").run(job.id,attempt,createHash("sha256").update(token).digest("hex"),1,JSON.stringify(run));
   job.state="starting";job.run={attempt};job.question=undefined;job.error=undefined;job.update="Starting a worker.";
   this.store.db.prepare("UPDATE jobs SET state=?,data=?,dirty=1 WHERE id=? AND state='ready'").run(job.state,JSON.stringify(job),job.id);
   this.store.autonomousEvent("job",job.id,job);
   this.store.db.exec("COMMIT");this.changed(job);return{job,run,token,previous:prior};
  }catch(error){this.store.db.exec("ROLLBACK");throw error;}
 }
 authorize(id:string,token:string,requestId?:string,action?:string):Run{
  if(!/^[a-f0-9]{64}$/.test(token))throw new JobError("Invalid worker token.",401);
  let row=this.store.db.prepare("SELECT token_hash,data FROM runs WHERE job_id=? AND active=1 ORDER BY attempt DESC LIMIT 1").get(id);
  if(!row&&action==="finish"&&requestId)row=this.store.db.prepare("SELECT r.token_hash,r.data FROM runs r JOIN worker_reports w ON w.job_id=r.job_id AND w.attempt=r.attempt WHERE r.job_id=? AND w.request_id=? ORDER BY r.attempt DESC LIMIT 1").get(id,requestId);
  const actual=createHash("sha256").update(token).digest();const expected=Buffer.from(String(row?.token_hash||"0".repeat(64)),"hex");
  if(!row||expected.length!==actual.length||!timingSafeEqual(expected,actual))throw new JobError("Worker token is expired or belongs to another job.",401);
  return JSON.parse(String(row.data)) as Run;
 }
 endRun(id:string){this.store.db.prepare("UPDATE runs SET active=0 WHERE job_id=?").run(id);}
 finish(id:string,result:string){
  const job=this.get(id);if(!["starting","running","needs_you"].includes(job.state))throw new JobError("Job is not active.");
  if(this.list().some(j=>j.parentId===id&&!["done","cancelled"].includes(j.state)))throw new JobError("Finish or cancel active subtasks first.");
  if(job.question&&!job.question.answer)throw new JobError("An open question must be resolved first.");
  job.result=redact(result).slice(0,24000);this.save(job);this.endRun(id);return this.transition(id,"done","Worker called finish_job. See the result for files, tests and any commits.");
 }
 report(id:string,run:Run,requestId:string,action:string,data:Record<string,unknown>):unknown{
  if(!requestId||requestId.length>200)throw new JobError("Invalid report ID.",400);
  const existing=this.store.db.prepare("SELECT response FROM worker_reports WHERE job_id=? AND attempt=? AND request_id=?").get(id,run.attempt,requestId);
  if(existing&&action!=="question")return JSON.parse(String(existing.response));
  const freshPhase=action==="boot"||typeof data.sequence!=="number"||data.sequence>(run.sequence||0);
  this.updateRun(id,run.attempt,{lastReport:Date.now(),...(freshPhase&&typeof data.phase==="string"?{phase:data.phase}:{}),...(freshPhase&&typeof data.sequence==="number"?{sequence:data.sequence}:{}),...(data.ready===true?{booted:true}:{}),...(action==="boot"?{booted:true,tools:Array.isArray(data.tools)?data.tools.filter((v):v is string=>typeof v==="string").slice(0,200):[]}: {})});
  let response:unknown;
  if(action==="heartbeat"||action==="boot"){
   const current=this.get(id);
   if(freshPhase&&data.phase==="working")this.updateRun(id,run.attempt,{startedWork:true});
   const fresh=this.run(id,run.attempt);
   if(freshPhase&&data.phase==="idle"&&fresh.promptSent&&fresh.startedWork&&["starting","running"].includes(current.state))this.question(id,"Worker became idle without finish_job. Inspect its Rex session before retrying.");
   response={state:this.get(id).state};
  }else if(action==="progress"){const location:Partial<Run>={};for(const key of ["cwd","worktree","branch"] as const)if(typeof data[key]==="string"&&data[key].length<4096)location[key]=data[key];if(Object.keys(location).length)this.updateRun(id,run.attempt,location);this.transition(id,this.get(id).state,typeof data.text==="string"?data.text:"Working");response={ok:true};}
  else if(action==="question"){
   if(typeof data.text!=="string")throw new JobError("Question text required.",400);
   const key=id+":"+run.attempt+":"+requestId;
   response=this.question(id,data.text,data.kind==="approval"?"approval":"question",key);
  }else if(action==="finish"){
   if(typeof data.result!=="string"||!data.result.trim())throw new JobError("A result is required.",400);
   response=this.finish(id,data.result);
  }else throw new JobError("Unknown worker action.",404);
  if(action!=="question")this.store.db.prepare("INSERT OR IGNORE INTO worker_reports VALUES(?,?,?,?)").run(id,run.attempt,requestId,JSON.stringify(response));
  return response;
 }
 async workerRequest(id:string,token:string,action:string,data:Record<string,unknown>){
  const requestId=typeof data.requestId==="string"?data.requestId:"";
  const run=this.authorize(id,token,requestId,action);
  if(action==="subtask"){
   if(typeof data.title!=="string"||typeof data.prompt!=="string")throw new JobError("Subtask instructions required.",400);
   const parent=this.get(id);return this.create({title:data.title,prompt:data.prompt,repo:parent.repo,cwd:typeof data.cwd==="string"?data.cwd:run.cwd||run.worktree||parent.cwd||this.repos[parent.repo],useWorktree:data.useWorktree===true,parentId:id},"worker:"+id+":"+run.attempt+":"+requestId);
  }
  return this.report(id,run,requestId,action,data);
 }
 async reconcile(){
  if(!this.board||this.closed)return;
  if(this.syncTask){this.resync=true;return this.syncTask;}
  this.syncTask=(async()=>{do{this.resync=false;try{await this.sync();}catch{this.lastError="Vikunja is unavailable; local job state is retained.";break;}}while(this.resync&&!this.closed);})().finally(()=>{this.syncTask=undefined;});
  return this.syncTask;
 }
 private async sync(){
  const board=this.board!;const tasks=await board.list();this.lastError=undefined;
  const external=new Map(tasks.map(t=>[t.id,t]));const created=new Set<number>();
  for(const task of tasks){
   let job=this.list().find(j=>j.taskId===task.id);
   const id=taskJobId(task);
   if(!job&&id){try{job=this.get(id);job.taskId=task.id;this.save(job);this.store.db.prepare("UPDATE jobs SET board_status='synced' WHERE id=?").run(id);}catch{continue;}}
   if(!job){
    // Board imports use the explicitly configured project's default repository.
    const repo=Object.keys(this.repos)[0];if(!repo)continue;
    job={id:randomUUID(),title:redact(task.title),repo,prompt:redact(taskPrompt(task)||task.title),state:"ready",taskId:task.id,updated:Date.now(),update:"Imported from Vikunja.",approvalRequired:true};
    job.state="needs_you";job.update="Imported task needs approval before a worker can run.";
    const imported=job;
    this.store.transaction(()=>{this.store.db.prepare("INSERT INTO jobs(id,task_id,state,data,board_status) VALUES(?,?,?,?,?)").run(imported.id,task.id,imported.state,JSON.stringify(imported),"synced");this.store.autonomousEvent("job",imported.id,imported);});this.changed(job);
   }
   const row=this.store.db.prepare("SELECT dirty FROM jobs WHERE id=?").get(job.id)!;
   if(!row.dirty){
    const column=board.column(task);
    if(task.title!==job.title||taskPrompt(task)!==job.prompt){job.title=redact(task.title);job.prompt=redact(taskPrompt(task));this.save(job,false);}
    if(column&&column!==jobColumn(job.state)){
     if(column==="done"){this.save(job);job.update="Only finish_job can confirm completion.";this.save(job);}
     else if(column==="needs_you"&&["ready","running","starting"].includes(job.state))this.transition(job.id,"needs_you","Moved to Needs you in Vikunja.");
     else if(column==="ready"&&job.state==="failed")this.transition(job.id,"ready","Retry requested in Vikunja.");
     else if(column==="ready"&&job.state==="needs_you"&&!job.approvalRequired&&!job.question)this.transition(job.id,"ready","Moved to Ready in Vikunja.");
     else this.save(job);
    }
   }
  }
  for(let job of this.list()){
   let row=this.store.db.prepare("SELECT board_status,dirty FROM jobs WHERE id=?").get(job.id)!;
   if(!job.taskId&&row.board_status==="pending"){
    this.store.db.prepare("UPDATE jobs SET board_status='creating' WHERE id=?").run(job.id);
    try{job.taskId=await board.create(job);created.add(job.taskId);this.save(job);this.store.db.prepare("UPDATE jobs SET board_status='synced' WHERE id=?").run(job.id);}
    catch{this.store.db.prepare("UPDATE jobs SET board_status='uncertain' WHERE id=?").run(job.id);this.transition(job.id,"failed","Board creation outcome is unclear. Reconciliation will bind the existing task, never blindly create another.");continue;}
   }
   job=this.get(job.id);row=this.store.db.prepare("SELECT dirty FROM jobs WHERE id=?").get(job.id)!;
   if(job.taskId&&!external.has(job.taskId)&&!created.has(job.taskId)){
    if(!["done","cancelled","failed"].includes(job.state)){
     job=this.transition(job.id,"cancelled","The Vikunja task was deleted. Worker cancellation requested; worktree retained.");this.endRun(job.id);await this.onCancel?.(job);
    }
    this.store.db.prepare("UPDATE jobs SET dirty=0 WHERE id=?").run(job.id);continue;
   }
   if(job.taskId&&row.dirty){
    await board.sync(job);this.store.db.prepare("UPDATE jobs SET dirty=0 WHERE id=? AND data=?").run(job.id,JSON.stringify(job));
   }
  }
 }
 webhook(raw:Buffer){
  const digest=createHash("sha256").update(raw).digest("hex");
  const fresh=this.store.db.prepare("INSERT OR IGNORE INTO webhook_receipts VALUES(?,?)").run(digest,Date.now()).changes===1;
  if(fresh)void this.reconcile();return fresh;
 }
 start(){this.timer=setInterval(()=>{void this.reconcile();},30_000);this.timer.unref();void this.reconcile();}
 async close(){this.closed=true;clearInterval(this.timer);await this.syncTask;}
}
