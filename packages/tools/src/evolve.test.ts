import {test} from "node:test";
import assert from "node:assert/strict";
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {randomUUID} from "node:crypto";
import type {Jobs} from "@thea/jobs";
import {Evolution} from "./evolve.js";
test("self-updates do not start a worker without a live supervisor",async()=>{
 const home=mkdtempSync(join(tmpdir(),"thea-evolve-"));
 try{const evolve=new Evolution({} as Jobs,{home,source:home,dbPath:join(home,"db"),port:4310});await assert.rejects(evolve.create("Add a capability","fixture"),/supervisor is not running/);}finally{rmSync(home,{recursive:true,force:true});}
});
test("release approval pins the independently tested commit and records delegated authority",()=>{
 const home=mkdtempSync(join(tmpdir(),"thea-evolve-")),dir=join(home,".local/releases"),id=randomUUID();
 mkdirSync(join(dir,"requests"),{recursive:true});writeFileSync(join(dir,"heartbeat.json"),JSON.stringify({time:Date.now()}));
 writeFileSync(join(dir,"requests",id+".json"),JSON.stringify({id,goal:"Assigned change",created:Date.now(),state:"ready",commit:"abc123",tests:{passed:true,command:"yarn check"},trial:{passed:true},protected:{private:"not public"}}));
 const evolve=new Evolution({} as Jobs,{home,source:home,dbPath:join(home,"db"),port:4310});
 try{
 assert.equal("protected" in evolve.list()[0]!,false);assert.throws(()=>evolve.approve(id,"wrong","Approve"),/current tested commit/);
 const approved=evolve.approve(id,"abc123","Tests and trial verified for the assigned change");assert.equal(approved.approvedBy,"thea");assert.equal(approved.state,"approved");
 assert.equal(JSON.parse(readFileSync(join(dir,"requests",id+".json"),"utf8")).commit,"abc123");assert.throws(()=>evolve.approve(id,"abc123","Again"));
 }finally{evolve.close();rmSync(home,{recursive:true,force:true});}
});
