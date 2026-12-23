import {test} from "node:test";import assert from "node:assert/strict";
import {mkdtempSync,rmSync} from "node:fs";import {tmpdir} from "node:os";import {join} from "node:path";
import {Store} from "@thea/db";import type {Job} from "@thea/shared";import {Announcements} from "./announcements.js";
const job=(id:string,state:Job["state"]):Job=>({id,title:"Fixture "+id,repo:"fixture",prompt:"Work",state,taskId:1,updated:Date.now(),update:"Working",approvalRequired:false});
test("progress stays silent; unresolved questions, failures and completion queue once",()=>{
 const db=new Store(":memory:");try{
  const j=job("a","running");db.queueAnnouncement(j);assert.equal(new Announcements(db).pending().length,0);
  j.state="needs_you";j.question={id:"q",text:"Which colour?",kind:"question"};db.queueAnnouncement(j);db.queueAnnouncement(j);
  assert.equal(new Announcements(db).pending().length,1);
  j.question.answer="blue";j.state="running";db.queueAnnouncement(j);assert.equal(new Announcements(db).pending().length,0);
  j.state="failed";db.queueAnnouncement(j);assert.equal(new Announcements(db).pending()[0]?.kind,"failed");
  j.state="ready";db.queueAnnouncement(j);assert.equal(new Announcements(db).pending().length,0);
  j.state="done";db.queueAnnouncement(j);db.queueAnnouncement(j);assert.equal(new Announcements(db).pending().length,1);
 }finally{db.close();}
});
test("nearby updates coalesce, delivery acknowledgments dedupe, and uncertainty never blindly replays",()=>{
 const db=new Store(":memory:");try{
  for(const id of ["one","two","three","four"])db.queueAnnouncement(job(id,"done"));
  const queue=new Announcements(db,0);const batch=queue.prepare("s",Date.now()+1)!;
  assert.equal(batch.ids.length,4);assert.match(batch.text,/4 jobs finished/);assert.ok(Buffer.byteLength(batch.text)<=480);
  queue.acknowledge("s",batch.eventId);queue.acknowledge("s",batch.eventId);
  assert.equal(queue.prepare("new",Date.now()),undefined);assert.equal(db.db.prepare("SELECT count(*) AS n FROM announcements WHERE state='delivered'").get()?.n,4);
  db.queueAnnouncement(job("late","done"));const unclear=queue.prepare("s",0)!;queue.uncertain("s",unclear.eventId);
  assert.equal(queue.health().uncertain,1);assert.equal(queue.prepare("new",0),undefined);
 }finally{db.close();}
});
test("offline updates survive restart; in-flight deliveries become uncertain",()=>{
 const dir=mkdtempSync(join(tmpdir(),"thea-announcements-"));const path=join(dir,"test.db");
 try{
  let db=new Store(path);db.queueAnnouncement(job("a","done"));db.close();
  db=new Store(path);const queue=new Announcements(db,0);assert.equal(queue.health().pending,1);assert.match(queue.prepare("s",Date.now()+1)!.text,/while you were away/);db.close();
  db=new Store(path);assert.equal(new Announcements(db).health().uncertain,1);assert.equal(new Announcements(db).health().pending,0);db.close();
 }finally{rmSync(dir,{recursive:true,force:true});}
});
