import {test} from "node:test";
import assert from "node:assert/strict";
import {Store} from "@thea/db";
import type {BrainPort,BrainRequest} from "@thea/shared";
import {WhatsAppService,phone,type TextTransport} from "./index.js";
import {incomingText} from "./transport.js";

function fixture(){
 const store=new Store(":memory:"),requests:BrainRequest[]=[],sent:{id:string;text:string;jid:string}[]=[];
 let online=true,fail=false,sequence=0,echo!:(id:string)=>boolean;
 const brain:BrainPort={async ask(request){requests.push(request);return{status:"answered",answer:"Verified answer"};},async cancel(){},health(){return{state:"ready",model:"fixture",thinking:"low",login:"verified"};},async shutdown(){}};
 const transport:TextTransport={async open(e){echo=e.isEcho;e.status("connected");},connected:()=>online,messageId:()=>"sent-"+(++sequence),async send(jid,text,id){sent.push({jid,text,id});if(fail)throw Error("Ambiguous send");},async close(){online=false;}};
 const service=new WhatsAppService(store,brain,transport);
 return{store,brain,transport,service,requests,sent,echo:(id:string)=>echo(id),setFail:()=>{fail=true;},async drain(){for(let i=0;i<4;i++)await service.tick();},async close(){await service.close();store.close();}};
}
const message={id:"in-1",jid:"15550000001@s.whatsapp.net",text:"Check the repository",timestamp:Date.now()};
test("durable text deduplication, same brain, reply routing and echo protection",async()=>{
 const f=fixture();try{await f.service.start();f.service.accept(message);f.service.accept(message);await f.drain();
 assert.equal(f.requests.length,1);assert.equal(f.requests[0]?.channel,"whatsapp:"+message.jid);
 assert.equal(f.sent.length,1);assert.equal(f.sent[0]?.jid,message.jid);assert.equal(f.sent[0]!.text,"Verified answer","replies must not add a speaker prefix");
 assert.equal(f.echo(f.sent[0]!.id),true);f.service.accept({...message,id:f.sent[0]!.id,text:f.sent[0]!.text});await f.drain();assert.equal(f.requests.length,1);
 }finally{await f.close();}
});
test("uncertain sends are not blindly repeated",async()=>{
 const f=fixture();try{await f.service.start();f.setFail();f.service.accept(message);await f.drain();assert.equal(f.sent.length,1);await f.drain();assert.equal(f.sent.length,1);assert.equal(f.service.health().uncertain,1);}finally{await f.close();}
});
test("restart retains pending work but marks interrupted model work uncertain",async()=>{
 const f=fixture();let second:WhatsAppService|undefined;try{
 f.store.db.prepare("INSERT INTO whatsapp_inbox(id,jid,text,received,state) VALUES(?,?,?,?,?)").run("crash",message.jid,"Do not replay",1,"processing");
 second=new WhatsAppService(f.store,f.brain,f.transport);await second.tick();assert.equal(f.requests.length,0);assert.equal(second.health().uncertain,1);
 }finally{await second?.close();await f.close();}
});
test("stop interrupts rather than waiting behind the active WhatsApp request",async()=>{
 const f=fixture();let finish!:(result:{status:"stopped";answer:string})=>void;let stopped=false;
 f.brain.ask=async request=>{if(request.mode==="stop"){stopped=true;finish({status:"stopped",answer:"Stopped"});return{status:"stopped",answer:"Stopped"};}return new Promise(yes=>{finish=yes;});};
 try{await f.service.start();f.service.accept(message);await new Promise(yes=>setImmediate(yes));f.service.accept({...message,id:"stop",text:"/stop"});await f.drain();assert.equal(stopped,true);}finally{await f.close();}
});
test("settings persist, apply at once, and a removed number is cut off mid-request",async()=>{
 const f=fixture();let again:WhatsAppService|undefined;try{
 await f.service.start();await f.service.configure({add:"+1 555 000 0001"});
 let finish!:(value:{status:"answered";answer:string})=>void;const cancelled:string[]=[];
 f.brain.ask=()=>new Promise(yes=>{finish=yes;});f.brain.cancel=async ids=>{cancelled.push(...ids);};
 f.service.accept(message);await new Promise(yes=>setImmediate(yes));f.service.accept({...message,id:"queued"});
 await f.service.configure({remove:"15550000001"});assert.equal(cancelled.length,1);
 finish({status:"answered",answer:"Private result"});await f.drain();
 assert.equal(f.sent.length,0,"no reply reaches a removed number");f.service.accept({...message,id:"later"});assert.equal(f.service.health().busy,0);assert.equal(f.service.health().pending,0);
 await f.service.configure({enabled:false,add:"447700900123"});assert.equal(f.service.health().state,"off");
 again=new WhatsAppService(f.store,f.brain,f.transport,undefined,undefined,{enabled:true,allow:["999999999"]});
 const status=await again.status();assert.equal(status.enabled,false);assert.deepEqual(status.allow,["447700900123"],"first-run values never overwrite saved ones");
 }finally{await again?.close();await f.close();}
});
test("phone numbers are read as people write them",()=>{
 for(const value of ["+44 7700 900123","0044 7700 900123","44-7700-900123"])assert.equal(phone(value),"447700900123");
 for(const value of ["07700 900123","","abc","+44 7700 900123 ext 4",447700900123,"1".repeat(16)])assert.throws(()=>phone(value));
});
test("fresh text only; self-chat works; groups, unknowns, forged aliases, stale history and media do not",async()=>{
 const now=Date.now(),seconds=Math.floor(now/1000);
 const opts={me:{id:"15550000001:4@s.whatsapp.net",lid:"999:4@lid"},pnForLid:async()=>null,allow:new Set<string>(),startedAt:(seconds-1)*1000,isEcho:()=>false,now};
 const packet={key:{id:"m",remoteJid:message.jid,fromMe:true},message:{conversation:"hello"},messageTimestamp:seconds};
 assert.equal((await incomingText(packet,"notify",opts))?.text,"hello");
 assert.equal((await incomingText(packet,"append",opts))?.text,"hello");
 for(const bad of [
 {...packet,key:{...packet.key,remoteJid:"123@g.us"}},
 {...packet,key:{...packet.key,remoteJid:"15550000002@s.whatsapp.net",fromMe:false}},
 {...packet,key:{...packet.key,remoteJid:"888@lid",remoteJidAlt:message.jid,fromMe:false}},
 {...packet,messageTimestamp:seconds-30},
 {...packet,message:{imageMessage:{caption:"Do not model this"}}},
 {...packet,message:{audioMessage:{}}},
 {...packet,message:{reactionMessage:{text:"👍"}}},
 ])assert.equal(await incomingText(bad,"notify",opts),undefined);
 assert.equal(await incomingText(packet,"notify",{...opts,isEcho:()=>true}),undefined);
 assert.equal(await incomingText({...packet,key:{...packet.key,fromMe:false}},"notify",opts),undefined);
 const allowed={...packet,key:{...packet.key,remoteJid:"15550000002@s.whatsapp.net",fromMe:false}};
 assert.equal((await incomingText(allowed,"notify",{...opts,allow:new Set(["15550000002@s.whatsapp.net"])}))?.jid,"15550000002@s.whatsapp.net");
 assert.equal(await incomingText(allowed,"append",{...opts,allow:new Set(["15550000002@s.whatsapp.net"])}),undefined);
});
