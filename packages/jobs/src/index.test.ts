import {test} from "node:test";import assert from "node:assert/strict";import {Store} from "@thea/db";import type {Job} from "@thea/shared";import type {Board,BoardTask} from "@thea/vikunja";import {marker} from "@thea/vikunja";import {Jobs} from "./index.js";
export function fakeBoard(){const tasks:BoardTask[]=[];const columns=new Map<number,"ready"|"running"|"needs_you"|"done">();const board:Board={async list(){return tasks;},async create(job){const id=tasks.length+1;tasks.push({id,title:job.title,description:marker(job.id)+"\n"+job.prompt,project_id:1,done:false});columns.set(id,"ready");return id;},async sync(job){columns.set(job.taskId!,job.state==="ready"?"ready":["starting","running"].includes(job.state)?"running":["done","cancelled"].includes(job.state)?"done":"needs_you");},column(task){return columns.get(task.id);}};return{board,tasks,columns};}
test("task cwd is explicit and worktrees are opt-in, without requiring a git repository",async()=>{
 const store=new Store(":memory:");const f=fakeBoard();const jobs=new Jobs(store,f.board,{thea:"/tmp/legacy"});
 try{
  const job=await jobs.create({title:"Research",cwd:"/tmp",prompt:"Inspect a fixture"},"direct");
  assert.equal(job.cwd,"/tmp");assert.equal(job.useWorktree,false);
  await assert.rejects(jobs.create({title:"Missing",cwd:"/this-path-does-not-exist-thea",prompt:"Work"},"missing"),/existing directory/);
  const isolated=await jobs.create({title:"Isolated",cwd:"/tmp",useWorktree:true,prompt:"Work"},"isolated");assert.equal(isolated.useWorktree,true);
 }finally{await jobs.close();store.close();}
});
test("create is idempotent and only service transitions change job state",async()=>{
 const store=new Store(":memory:");const f=fakeBoard();const jobs=new Jobs(store,f.board,{thea:"/tmp/repo"});
 try{const input={title:"Fix CI",repo:"thea",prompt:"Fix and test CI"};const a=await jobs.create(input,"same"),b=await jobs.create(input,"same");assert.equal(a.id,b.id);assert.equal(f.tasks.length,1);assert.throws(()=>jobs.transition(a.id,"done","Pretend"),/Invalid/);await jobs.cancel(a.id);assert.equal(jobs.get(a.id).state,"cancelled");await assert.rejects(jobs.retry(a.id));}
 finally{await jobs.close();store.close();}
});
test("moving a board card cannot falsely finish work; explicit approvals are required",async()=>{
 const store=new Store(":memory:");const f=fakeBoard();const jobs=new Jobs(store,f.board,{thea:"/tmp/repo"});
 try{const job=await jobs.create({title:"Review",repo:"thea",prompt:"Review",requiresApproval:true},"key");assert.equal(job.state,"needs_you");
  f.columns.set(job.taskId!,"done");await jobs.reconcile();assert.equal(jobs.get(job.id).state,"needs_you");assert.equal(f.columns.get(job.taskId!),"needs_you");
  await jobs.approve(job.id,undefined,jobs.get(job.id).updated);assert.equal(jobs.get(job.id).state,"ready");
 }finally{await jobs.close();store.close();}
});
test("deleting an authoritative board task cancels its cached ready job",async()=>{const store=new Store(":memory:");const f=fakeBoard();const jobs=new Jobs(store,f.board,{thea:"/tmp"});try{const job=await jobs.create({title:"Job",repo:"thea",prompt:"Work"},"key");f.tasks.splice(0);await jobs.reconcile();assert.equal(jobs.get(job.id).state,"cancelled");assert.equal(jobs.claim(),undefined);}finally{await jobs.close();store.close();}});
test("webhook duplicates are ignored and a timed-out create is never blindly repeated",async()=>{
 const store=new Store(":memory:");let calls=0;const f=fakeBoard();f.board.create=async()=>{calls++;throw new Error("Unclear")};const jobs=new Jobs(store,f.board,{thea:"/tmp"});
 try{const job=await jobs.create({title:"Job",repo:"thea",prompt:"Work"},"key");await jobs.reconcile();assert.equal(calls,1);assert.equal(job.state,"failed");assert.equal(jobs.webhook(Buffer.from("{}")),true);assert.equal(jobs.webhook(Buffer.from("{}")),false);}
 finally{await jobs.close();store.close();}
});
