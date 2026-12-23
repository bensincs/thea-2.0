import {test} from "node:test";import assert from "node:assert/strict";import {Store} from "@thea/db";import {Jobs,approvalRevision} from "./index.js";import {marker,type Board,type BoardTask} from "@thea/vikunja";
function fixture(){const store=new Store(":memory:");let next=0;const tasks:BoardTask[]=[];const board:Board={async list(){return tasks;},async create(job){const id=++next;tasks.push({id,title:job.title,description:marker(job.id)+"\n"+job.prompt,project_id:1,done:false});return id;},async sync(){},column(){return undefined;}};return{store,jobs:new Jobs(store,board,{thea:"/tmp/fixture"})};}
test("transactional claims enforce the concurrency limit and never claim a job twice",async()=>{
 const{store,jobs}=fixture();try{
  for(let i=0;i<3;i++)await jobs.create({title:"Job "+i,repo:"thea",prompt:"Work"},"key"+i);
  const a=jobs.claim(2)!,b=jobs.claim(2)!;assert.ok(a&&b);assert.notEqual(a.job.id,b.job.id);assert.equal(jobs.claim(2),undefined);
  assert.throws(()=>jobs.authorize(b.job.id,a.token),/expired|another/);
  jobs.finish(a.job.id,"Explicit worker completion");assert.ok(jobs.claim(2));
 }finally{await jobs.close();store.close();}
});
test("Thea approves using content revisions that survive heartbeat metadata but reject changed intent",async()=>{
 const{store,jobs}=fixture();try{
  const job=await jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");const claim=jobs.claim()!;
  jobs.transition(job.id,"running","Running");const question=jobs.question(job.id,"Approve the fixture step?","approval");
  const revision=approvalRevision(jobs.get(job.id));jobs.updateRun(job.id,claim.run.attempt,{lastReport:Date.now()+10000});
  assert.equal(approvalRevision(jobs.get(job.id)),revision);
  await jobs.approve(job.id,question.id,revision,"thea","Within the goal");
  assert.equal(jobs.get(job.id).state,"running");
  await assert.rejects(jobs.approve(job.id,question.id,revision,"thea"),/changed|pending/);
  jobs.question(job.id,"A different step?","approval");await assert.rejects(jobs.approve(job.id,question.id,revision,"thea"),/changed/);
 }finally{await jobs.close();store.close();}
});
test("retry rotates token and branch attempt; old worker cannot report into a new attempt",async()=>{
 const{store,jobs}=fixture();try{
  await jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");const a=jobs.claim()!;
  jobs.endRun(a.job.id);jobs.transition(a.job.id,"failed","Worker exited");await jobs.retry(a.job.id);const b=jobs.claim()!;
  assert.equal(b.run.attempt,2);assert.notEqual(a.token,b.token);assert.throws(()=>jobs.authorize(a.job.id,a.token));assert.equal(jobs.authorize(b.job.id,b.token).attempt,2);
 }finally{await jobs.close();store.close();}
});
test("autonomous retries stop at their bounded attempt count",async()=>{
 const{store,jobs}=fixture();try{
  const job=await jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");jobs.claim();
  jobs.endRun(job.id);jobs.transition(job.id,"failed","Worker exited");
  await assert.rejects(jobs.retry(job.id,"thea",1),/retry limit/);
  assert.equal(jobs.get(job.id).state,"failed");
 }finally{await jobs.close();store.close();}
});
test("questions survive a service restart and finish is the only success signal",async()=>{
 const{store,jobs}=fixture();let restarted:Jobs|undefined;try{
  await jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");const a=jobs.claim()!;
  jobs.updateRun(a.job.id,1,{promptSent:true,startedWork:true});jobs.transition(a.job.id,"running","Running");
  jobs.report(a.job.id,a.run,"question","question",{text:"Which value?"});
  restarted=new Jobs(store,jobs.board,{thea:"/tmp/fixture"});
  assert.equal(restarted.get(a.job.id).state,"needs_you");
  await restarted.answer(a.job.id,"blue");
  const response=restarted.report(a.job.id,a.run,"question","question",{text:"Which value?"}) as {answer:string};assert.equal(response.answer,"blue");
  restarted.report(a.job.id,a.run,"finish","finish",{result:"Done on assigned branch"});
  const run=restarted.authorize(a.job.id,a.token,"finish","finish");
  assert.equal((restarted.report(a.job.id,run,"finish","finish",{}) as {state:string}).state,"done");
 }finally{await jobs.close();await restarted?.close();store.close();}
});
test("idle without finish_job needs attention and out-of-order heartbeats cannot undo working state",async()=>{
 const{store,jobs}=fixture();try{
  const job=await jobs.create({title:"Work",repo:"thea",prompt:"Work"},"key");const claim=jobs.claim()!;
  jobs.updateRun(job.id,1,{promptSent:true});jobs.transition(job.id,"running","Running");
  jobs.report(job.id,claim.run,"working","heartbeat",{phase:"working",sequence:2});
  jobs.report(job.id,jobs.run(job.id,1),"old-idle","heartbeat",{phase:"idle",sequence:1});
  assert.equal(jobs.get(job.id).state,"running");
  jobs.report(job.id,jobs.run(job.id,1),"idle","heartbeat",{phase:"idle",sequence:3});
  assert.equal(jobs.get(job.id).state,"needs_you");assert.notEqual(jobs.get(job.id).state,"done");
 }finally{await jobs.close();store.close();}
});
test("subtasks are one level deep and at most five; cancellation propagates",async()=>{
 const{store,jobs}=fixture();try{
  const parent=await jobs.create({title:"Parent",repo:"thea",prompt:"Work"},"parent");
  const children=[];for(let i=0;i<5;i++)children.push(await jobs.create({title:"Child",repo:"thea",prompt:"Work",parentId:parent.id},"child"+i));
  await assert.rejects(jobs.create({title:"Too many",repo:"thea",prompt:"Work",parentId:parent.id},"six"),/five/);
  await assert.rejects(jobs.create({title:"Deep",repo:"thea",prompt:"Work",parentId:children[0]!.id},"deep"),/one level/);
  await jobs.cancel(parent.id);assert.ok(children.every(child=>jobs.get(child.id).state==="cancelled"));
 }finally{await jobs.close();store.close();}
});
