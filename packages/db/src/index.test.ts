import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { Store } from "./index.js";
test("domain changes and autonomous events roll back atomically",()=>{
 const db=new Store(":memory:");
 try{
  const request={id:"review",action:"Fixture",status:"pending" as const,time:Date.now()};
  assert.throws(()=>db.transaction(()=>{db.db.prepare("INSERT INTO approvals VALUES(?,?,?,?)").run(request.id,request.action,request.status,request.time);db.autonomousEvent("approval",request.id,request);throw new Error("Rollback");}));
  assert.equal(db.db.prepare("SELECT count(*) AS n FROM approvals").get()?.n,0);
  assert.equal(db.db.prepare("SELECT count(*) AS n FROM autonomy_inbox").get()?.n,0);
 }finally{db.close();}
});
test("events and delegation ownership survive restart without action replay", () => {
 const dir=mkdtempSync(join(tmpdir(),"thea-db-")); const path=join(dir,"test.db");
 try {
  let db=new Store(path); db.reserve("s","o");
  assert.equal(db.receive("s","e1"),true); assert.equal(db.receive("s","e1"),false);
  assert.equal(db.delegate("s","d"),true);
  db.turn("s","user","u","Hello",false);
  db.event({type:"voice",data:{state:"listening",session:"s"}}); db.close();
  db=new Store(path);
  assert.equal(db.delegate("s","d"),false);
  assert.equal(db.session("s")?.state,"closed");
  assert.equal(db.turns()[0]?.complete,true);
  assert.equal(db.events(0).length,1); assert.equal(db.events(1).length,0);
  assert.throws(()=>db.cancel("s","other"));
  db.close();
 } finally {rmSync(dir,{recursive:true,force:true});}
});
