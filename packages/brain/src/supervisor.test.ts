import {test} from "node:test";import assert from "node:assert/strict";
import {Store} from "@thea/db";import {Jobs} from "@thea/jobs";import {marker,type Board,type BoardTask} from "@thea/vikunja";
import type {BrainPort,BrainRequest} from "@thea/shared";import {Supervisor} from "./supervisor.js";
function fixture(handler:(request:BrainRequest)=>Promise<string>=async()=>"No action needed."){
 const store=new Store(":memory:");const tasks:BoardTask[]=[];
 const board:Board={async list(){return tasks;},async create(job){const id=tasks.length+1;tasks.push({id,title:job.title,description:marker(job.id)+"\n"+job.prompt,project_id:1,done:false});return id;},async sync(){},column(){return undefined;}};
 const jobs=new Jobs(store,board,{thea:"/tmp/fixture"});const requests:BrainRequest[]=[];
 const brain:BrainPort={async ask(request){requests.push(request);return{status:"answered",answer:await handler(request)};},async cancel(){},health(){return{state:"ready",model:"fixture",thinking:"low",login:"verified"};},async shutdown(){}};
 const supervisor=new Supervisor(store,brain,{enabled:true,intervalMs:0,maxRunsPerHour:100});
 return{store,jobs,brain,requests,supervisor,async close(){await supervisor.close();await jobs.close();store.close();}};
}
test("a pending job wakes Thea without a user message and she can approve it herself",async()=>{
 const f=fixture(async()=>{const job=f.jobs.list()[0]!;if(job.approvalRequired)await f.jobs.approve(job.id,job.question?.id,job.updated,"thea","Within the delegated goal");return "Approved the work.";});
 try{
  const job=await f.jobs.create({title:"Work",repo:"thea",prompt:"Work",requiresApproval:true},"key");
  await f.supervisor.tick();
  assert.equal(f.jobs.get(job.id).state,"ready");assert.equal(f.requests[0]?.source,"event");
  assert.equal(f.store.db.prepare("SELECT actor FROM decisions WHERE action='approve_job'").get()?.actor,"thea");
  assert.equal(f.store.db.prepare("SELECT count(*) AS n FROM autonomy_runs WHERE state='done'").get()?.n,1);
 }finally{await f.close();}
});
test("worker question and completion changes wake Thea, while heartbeats do not flood her inbox",async()=>{
 const f=fixture(async()=>{const job=f.jobs.list()[0]!;if(job.question&&!job.question.answer)await f.jobs.answer(job.id,"blue",false,job.question.id,"thea");return "Checked the job.";});
 try{
  const job=await f.jobs.create({title:"Work",repo:"thea",prompt:"Use blue"},"key");const claim=f.jobs.claim()!;
  f.jobs.transition(job.id,"running","Working");f.jobs.question(job.id,"Which colour?");
  await f.supervisor.tick();assert.equal(f.jobs.get(job.id).question?.answer,"blue");
  const count=()=>Number(f.store.db.prepare("SELECT count(*) AS n FROM autonomy_inbox").get()!.n);
  const before=count();for(let i=0;i<20;i++)f.jobs.updateRun(job.id,claim.run.attempt,{lastReport:Date.now()+i});assert.equal(count(),before);
  f.jobs.finish(job.id,"Created the blue file.");await f.supervisor.tick();
  assert.ok(f.requests.some(request=>request.text.includes('"state":"done"')));
 }finally{await f.close();}
});
test("pause is durable and pending events resume without being lost",async()=>{
 const f=fixture();let second:Supervisor|undefined;
 try{
  f.supervisor.pause();await f.jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");await f.supervisor.tick();assert.equal(f.requests.length,0);
  await f.supervisor.close();second=new Supervisor(f.store,f.brain,{enabled:true,intervalMs:0});
  assert.equal(second.health().paused,true);second.resume();await second.tick();assert.equal(f.requests.length,1);assert.equal(second.health().pending,0);
 }finally{await second?.close();await f.close();}
});
test("constructing a supervisor does not recover another instance before startup",async()=>{
 const f=fixture();let idle:Supervisor|undefined;
 try{
  await f.jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");f.store.db.prepare("UPDATE autonomy_inbox SET status='processing'").run();
  idle=new Supervisor(f.store,f.brain,{enabled:true});
  assert.equal(f.store.db.prepare("SELECT status FROM autonomy_inbox LIMIT 1").get()?.status,"processing");
 }finally{await idle?.close();await f.close();}
});
test("crashed processing becomes an investigation, never a blind replay",async()=>{
 const f=fixture();let second:Supervisor|undefined;
 try{
  const job=await f.jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");
  f.store.db.prepare("UPDATE autonomy_inbox SET status='processing'").run();
  second=new Supervisor(f.store,f.brain,{enabled:true,intervalMs:0});await second.tick();
  assert.ok(f.requests[0]?.text.includes("earlier run may already have acted"));
  assert.ok(f.requests[0]?.text.includes('"source":"recovery"'));
  assert.equal(second.health().uncertain,0);
  assert.equal(f.jobs.get(job.id).state,"ready");
 }finally{await second?.close();await f.close();}
});
test("failed recovery is bounded and hourly budgets preserve pending events",async()=>{
 const f=fixture(async()=>{throw new Error("Unclear outcome");});
 try{
  await f.jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");
  await f.supervisor.tick();await f.supervisor.tick();await f.supervisor.tick();
  assert.equal(f.requests.length,2);assert.equal(f.supervisor.health().pending,0);assert.ok(f.supervisor.health().uncertain>0);
 }finally{await f.close();}
 const g=fixture();let budget:Supervisor|undefined;
 try{
  budget=new Supervisor(g.store,g.brain,{enabled:true,intervalMs:0,maxRunsPerHour:1});
  await g.jobs.create({title:"One",repo:"thea",prompt:"Work"},"one");await budget.tick();
  await g.jobs.create({title:"Two",repo:"thea",prompt:"Work"},"two");await budget.tick();
  assert.equal(g.requests.length,1);assert.equal(budget.health().throttled,true);assert.ok(budget.health().pending>0);
 }finally{await budget?.close();await g.close();}
});
