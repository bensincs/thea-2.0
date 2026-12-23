import {test} from "node:test";import assert from "node:assert/strict";import {setTimeout as sleep} from "node:timers/promises";
import {Store} from "@thea/db";import type {Job,LiveEvent,Update,BrainPort} from "@thea/shared";import {VoiceService,type Connection,type VoicePolicy} from "./index.js";
function fixture(policy:VoicePolicy={},brain?:BrainPort){
 const store=new Store(":memory:");let event!:(event:LiveEvent)=>void;let context="";let closes=0;
 const sent:Record<string,unknown>[]=[];const updates:Update[]=[];
 const connection:Connection={answer:"v=0 answer",send(value){sent.push(value as Record<string,unknown>);},async close(){closes++;}};
 const voice=new VoiceService(store,{async open(_offer,onEvent,_end,seed){event=onEvent;context=seed||"";return connection;}},update=>updates.push(update),5000,brain,()=>{}, {gapMs:0,coalesceMs:0,pollMs:5000,...policy});
 return{store,voice,sent,updates,event:(value:LiveEvent)=>event(value),context:()=>context,closes:()=>closes,async close(){await voice.shutdown();store.close();}};
}
const finished:Job={id:"job",title:"Lifecycle fixture",repo:"fixture",prompt:"Work",state:"done",taskId:1,updated:Date.now(),update:"Finished",approvalRequired:false,result:"Verified."};
test("an update waits while Pi is working, then is delivered once in a quiet gap",async()=>{
 let finish!:(value:{status:"answered";answer:string})=>void;let working=true;
 const brain:BrainPort={ask:()=>new Promise(yes=>{finish=value=>{working=false;yes(value);};}),async cancel(){},health:()=>({state:working?"working":"ready",model:"fixture",thinking:"low",login:"verified"}),async shutdown(){}};
 const f=fixture({},brain);
 try{
  await f.voice.open("s","o","v=0");f.event({type:"session.input_transcript.delta",event_id:"u",delta:"Question",item_id:"u"});f.event({type:"session.delegation.created",event_id:"d",delegation:{id:"d"}});
  await sleep(650);f.store.queueAnnouncement(finished);await f.voice.maintain();
  assert.equal(f.sent.filter(e=>e.delegation_id===null).length,0);
  finish({status:"answered",answer:"Answer."});await sleep(3100);await f.voice.maintain();
  const updates=f.sent.filter(e=>e.delegation_id===null);assert.equal(updates.length,1);
  f.event({type:"session.commentary.appended",event_id:"ack",client_event_id:updates[0]!.event_id});
  await f.voice.maintain();assert.equal(f.sent.filter(e=>e.delegation_id===null).length,1);
  assert.equal(f.store.db.prepare("SELECT state FROM announcements").get()?.state,"delivered");
 }finally{await f.close();}
});
test("questions resolved by the autonomous brain are dropped before interrupting the user",async()=>{
 let working=true;const brain:BrainPort={async ask(){return{status:"answered",answer:"done"};},async cancel(){},health:()=>({state:working?"working":"ready",model:"fixture",thinking:"low",login:"verified"}),async shutdown(){}};
 const f=fixture({},brain);
 try{
  await f.voice.open("s","o","v=0");
  const question={...finished,state:"needs_you" as const,question:{id:"q",text:"Which colour?",kind:"question" as const}};
  f.store.queueAnnouncement(question);await f.voice.maintain();assert.equal(f.sent.length,0);
  f.store.queueAnnouncement({...question,state:"running",question:{...question.question,answer:"blue"}});
  working=false;await f.voice.maintain();assert.equal(f.sent.length,0);
 }finally{await f.close();}
});
test("reconnect seeds recent turns and silence closes the session without stopping background work",async()=>{
 const f=fixture({idleMs:20});
 try{
  f.store.turn("old","user","u","Remember Atlas",true);
  await f.voice.open("s","o","v=0");assert.match(f.context(),/Atlas/);await sleep(25);await f.voice.maintain();
  assert.equal(f.voice.status.state,"off");assert.equal(f.closes(),1);assert.match(f.voice.status.message!,/silence/);
 }finally{await f.close();}
});
test("rotation is requested before the configured lifetime and heartbeat also carries the request",async()=>{
 const f=fixture({rotateMs:20,idleMs:5000});
 try{
  await f.voice.open("s","o","v=0");await sleep(25);await f.voice.maintain();
  assert.equal(f.voice.status.reconnect,true);assert.equal(f.voice.heartbeat("s","o").reconnect,true);
  assert.equal(f.closes(),0);
 }finally{await f.close();}
});
