import {test} from "node:test";import assert from "node:assert/strict";
import {mkdtemp,writeFile,rm} from "node:fs/promises";import {join} from "node:path";import {tmpdir} from "node:os";
import type {ExtensionAPI} from "@earendil-works/pi-coding-agent";import worker,{reportId} from "./index.js";
test("provider tool IDs are bounded and stable for idempotent callbacks",()=>{const id="long-provider-call-".repeat(200);assert.equal(reportId(id).length,64);assert.equal(reportId(id),reportId(id));assert.notEqual(reportId(id),reportId(id+"x"));});
test("worker reports to Thea without replacing normal Pi tools",async()=>{
 const dir=await mkdtemp(join(tmpdir(),"thea-worker-extension-")),file=join(dir,"worker.json");
 const previous=process.env.THEA_WORKER_CONFIG;const names:string[]=[];
 await writeFile(file,JSON.stringify({jobId:"test",attempt:1,token:"0".repeat(64),serverUrl:"http://127.0.0.1:4310",model:"test",worktree:dir}),{mode:0o600});
 process.env.THEA_WORKER_CONFIG=file;
 try{
  worker({on(){},registerTool(tool:{name:string}){names.push(tool.name);}} as unknown as ExtensionAPI);
  for(const name of ["report_status","ask_thea","create_subtask","finish_job"])assert.ok(names.includes(name));
  assert.ok(!names.includes("bash")&&!names.includes("write"));
 }finally{if(previous===undefined)delete process.env.THEA_WORKER_CONFIG;else process.env.THEA_WORKER_CONFIG=previous;await rm(dir,{recursive:true,force:true});}
});
