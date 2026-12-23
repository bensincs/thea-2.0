import {test} from "node:test";import assert from "node:assert/strict";import type {ExtensionAPI} from "@earendil-works/pi-coding-agent";import type {Jobs} from "@thea/jobs";import {jobTools,JOB_TOOLS} from "./jobs.js";
test("orchestrator job tools are thin service calls, not HTTP or global extensions",async()=>{
 const calls:string[]=[];const tools=new Map<string,{execute:(id:string,p:unknown)=>Promise<unknown>}>();
 const service={create:async()=>{calls.push("create");return{id:"j"};},list:()=>{calls.push("list");return[];},get:()=>{calls.push("get");return{id:"j"};},approve:async()=>{calls.push("approve");},answer:async()=>{calls.push("answer");},cancel:async()=>{calls.push("cancel");},retry:async()=>{calls.push("retry");}} as unknown as Jobs;
 jobTools(service)({registerTool(tool:unknown){const t=tool as {name:string;execute:(id:string,p:unknown)=>Promise<unknown>};tools.set(t.name,t);}} as unknown as ExtensionAPI);
 assert.deepEqual([...tools.keys()],[...JOB_TOOLS]);
 for(const name of JOB_TOOLS)await tools.get(name)!.execute("call",{id:"j",title:"t",repo:"thea",prompt:"p",answer:"yes",revision:"opaque-revision",reason:"Within the delegated task"});
 assert.deepEqual(calls,["create","list","get","approve","answer","cancel","retry"]);
});
