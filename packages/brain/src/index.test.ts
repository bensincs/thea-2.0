import { test } from "node:test";
import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";
import type { BrainRequest } from "@thea/shared";
import { Brain, type Driver } from "./index.js";
function request(id:string,mode:BrainRequest["mode"]="ask"):BrainRequest{return{id,mode,text:id,turns:[],progress(){}};}
function fixture(){
 const calls:string[]=[];const steering:string[]=[];let resolve!:(text:string)=>void;let reject!:(error:Error)=>void;let aborted=0;
 const driver:Driver={run:async(text,first)=>{calls.push(text);first();return new Promise<string>((yes,no)=>{resolve=yes;reject=no;});},
  async steer(text){steering.push(text);return true;},async abort(){aborted++;reject?.(new Error("Aborted"));},dispose(){}};
 const brain=new Brain("test","low",async()=>driver);
 return{brain,calls,steering,finish:(text:string)=>resolve(text),aborted:()=>aborted};
}
test("one run at a time; separate questions queue",async()=>{
 const f=fixture();try{
  const a=f.brain.ask(request("first"));const b=f.brain.ask(request("second"));
  await sleep(0);assert.equal(f.calls.length,1);f.finish("one");assert.equal((await a).answer,"one");
  await sleep(0);assert.equal(f.calls.length,2);f.finish("two");assert.equal((await b).answer,"two");
 }finally{await f.brain.shutdown();}
});
test("correction steers the active run and suppresses the obsolete answer",async()=>{
 const f=fixture();try{
  const a=f.brain.ask(request("today"));await sleep(0);
  const b=f.brain.ask(request("yesterday","correct"));await sleep(0);
  assert.equal(f.steering.length,1);assert.equal((await a).status,"superseded");
  f.finish("Yesterday had no commits.");assert.equal((await b).answer,"Yesterday had no commits.");assert.equal(f.calls.length,1);
 }finally{await f.brain.shutdown();}
});
test("a user correction is not steered into an unrelated background event run",async()=>{
 const f=fixture();try{
  const event=f.brain.ask({...request("background"),source:"event"});await sleep(0);
  const user=f.brain.ask(request("Actually yesterday","correct"));await sleep(0);
  assert.equal(f.steering.length,0);f.finish("Background complete");await event;await sleep(0);
  f.finish("Yesterday");assert.equal((await user).answer,"Yesterday");
 }finally{await f.brain.shutdown();}
});
test("a WhatsApp correction cannot steer an unrelated voice request",async()=>{
 const f=fixture();try{
  const voice=f.brain.ask({...request("voice"),channel:"voice"});await sleep(0);
  const whatsapp=f.brain.ask({...request("Actually change that","correct"),channel:"whatsapp:owner"});await sleep(0);
  assert.equal(f.steering.length,0);f.finish("Voice answer");await voice;await sleep(0);f.finish("WhatsApp answer");assert.equal((await whatsapp).answer,"WhatsApp answer");
 }finally{await f.brain.shutdown();}
});
test("stop aborts Pi and discards queued work before confirming",async()=>{
 const f=fixture();try{
  const a=f.brain.ask(request("active"));const b=f.brain.ask(request("queued"));await sleep(0);
  const stop=await f.brain.ask(request("stop","stop"));
  assert.equal(f.aborted(),1);assert.equal((await a).status,"stopped");assert.equal((await b).status,"superseded");
  assert.equal(stop.answer,"Stopped the Pi work.");assert.equal(f.calls.length,1);
 }finally{await f.brain.shutdown();}
});
test("stop during driver initialization drops the pending request without starting a run",async()=>{
 let give!:(driver:Driver)=>void;let runs=0;
 const brain=new Brain("test","low",()=>new Promise(yes=>{give=yes;}));
 const pending=brain.ask(request("queued"));await sleep(0);
 const stopped=brain.ask(request("stop","stop"));
 give({async run(){runs++;return "must not run";},async steer(){return false;},async abort(){},dispose(){}});
 assert.equal((await pending).status,"superseded");assert.equal((await stopped).status,"stopped");assert.equal(runs,0);
 await brain.shutdown();
});
test("missing configured model stays unhealthy and never falls back",async()=>{
 const brain=new Brain("missing","low",async()=>{throw new Error("Configured model missing; no fallback.");});
 try{await sleep(0);assert.equal(brain.health().state,"error");await assert.rejects(brain.ask(request("ask")),/no fallback/);}
 finally{await brain.shutdown();}
});
test("background events never count as talking with the owner; a WhatsApp number is named",async()=>{
 const f=fixture();try{
  const event=f.brain.ask({...request("event"),source:"event"});await sleep(0);assert.equal(f.brain.conversing(),false);f.finish("ok");await event;
  const chat=f.brain.ask({...request("hello"),channel:"whatsapp:447700900123@s.whatsapp.net"});await sleep(0);assert.equal(f.brain.conversing(),true);assert.match(f.calls[1]!,/WhatsApp from \+447700900123/);f.finish("ok");await chat;
  assert.equal(f.brain.conversing(),false);
 }finally{await f.brain.shutdown();}
});
test("the model can change while idle; a bad one brings the old one back with nothing lost",async()=>{
 const opened:string[]=[],closed:string[]=[];
 const brain=new Brain("old","low",async(model,thinking)=>{opened.push(model+" "+thinking);if(model==="bad")throw new Error("Copilot model bad is unavailable.");return{async run(){return "from "+model;},async steer(){return false;},async abort(){},dispose(){closed.push(model);}};});
 try{
  assert.equal((await brain.ask(request("a"))).answer,"from old");await brain.change("new","high");assert.equal(brain.health().model,"new");assert.equal(brain.health().thinking,"high");assert.equal((await brain.ask(request("b"))).answer,"from new");
  const failing=brain.change("bad","low"),waiting=brain.ask(request("c"));await assert.rejects(failing,/unavailable/);assert.equal((await waiting).answer,"from new","a request made meanwhile is still answered");assert.equal(brain.health().model,"new");assert.equal(brain.health().state,"ready");
  assert.deepEqual(opened,["old low","new high","bad low","new high"]);assert.deepEqual(closed,["old","new"]);
 }finally{await brain.shutdown();}
});
test("a brain with no model yet waits to be set up instead of failing",async()=>{
 const brain=new Brain("","low",async()=>({async run(){return "hi";},async steer(){return false;},async abort(){},dispose(){}}));
 try{assert.equal(brain.health().state,"setup");await assert.rejects(brain.ask(request("a")),/AI account/);assert.equal(brain.health().state,"setup");await brain.change("small","low");assert.equal((await brain.ask(request("b"))).answer,"hi");}finally{await brain.shutdown();}
});
test("a busy brain refuses to change",async()=>{const f=fixture();try{const asked=f.brain.ask(request("a"));await sleep(0);await assert.rejects(f.brain.change("x","low"),/working on something/);f.finish("ok");await asked;}finally{await f.brain.shutdown();}});
