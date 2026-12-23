import { test } from "node:test";
import assert from "node:assert/strict";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Store } from "@thea/db";
import { approvals, Approvals, redact } from "./index.js";
test("orchestrator tools are audited, not blocked behind a human or read-only gate",()=>{
 const db=new Store(":memory:");const service=new Approvals(db);
 const hooks=new Map<string,(event:{toolName:string;isError:boolean})=>void>();
 approvals(service)({on(name:string,handler:unknown){hooks.set(name,handler as (event:{toolName:string;isError:boolean})=>void);}} as unknown as ExtensionAPI);
 try{
  assert.equal(hooks.has("tool_call"),false);assert.equal(hooks.has("user_bash"),false);
  hooks.get("tool_execution_end")!({toolName:"bash",isError:false});
  assert.equal(db.db.prepare("SELECT actor FROM decisions").get()?.actor,"thea");
  assert.equal(service.list().length,0);
 }finally{db.close();}
});
test("Thea can approve review records herself, with an audit trail and redaction",()=>{
 const db=new Store(":memory:");const service=new Approvals(db);
 try{
  const request=service.request("Deploy with Bearer secret");assert.ok(!request.action.includes("secret"));
  assert.equal(service.approve(request.id)?.status,"approved");assert.equal(service.list().length,0);
  assert.equal(db.db.prepare("SELECT actor FROM decisions WHERE action='approve_request'").get()?.actor,"thea");
  assert.equal(redact("ghp_abc123 Bearer private"),"[redacted GitHub token] Bearer [redacted]");
 }finally{db.close();}
});
