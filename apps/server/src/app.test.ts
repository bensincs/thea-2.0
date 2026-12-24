import { test } from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { request } from "node:http";
import { randomUUID } from "node:crypto";
import { mkdtemp, mkdir, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { LiveEvent } from "@thea/shared";
import { createApp } from "./app.js";
import { Brain } from "@thea/brain";
import { config } from "./config.js";

test("configuration fails closed for invalid endpoints, ports and missing deployment", () => {
 const valid={THEA_PORT:"4310",THEA_FOUNDRY_ENDPOINT:"https://resource.test",THEA_LIVE_DEPLOYMENT:"live"};
 assert.equal(config(valid).endpoint,"https://resource.test");
 assert.deepEqual(config({...valid,THEA_WHATSAPP_ENABLED:"true",THEA_WHATSAPP_ALLOW:"15550000001"}).whatsapp?.first,{enabled:true,allow:["15550000001"]});
 assert.throws(()=>config({...valid,THEA_WHATSAPP_ALLOW:"not-a-number"}));
 assert.equal(config({}).evolution,undefined,"changing her own code is opt-in");assert.ok(config({THEA_RELEASES_ENABLED:"true"}).evolution);
 assert.equal(config({}).endpoint,"","a new server starts without Foundry and is set up in the app");
 for(const env of [{...valid,THEA_PORT:"0"},{...valid,THEA_FOUNDRY_ENDPOINT:"https://user:secret@resource.test"},{...valid,THEA_FOUNDRY_ENDPOINT:"http://resource.test"}]) assert.throws(()=>config(env));
});
test("trial configuration isolates state and disables all live integrations",()=>{
 const home="/tmp/thea-trial-config";
 const env={THEA_HOME:home,THEA_TRIAL:"true",THEA_DB_PATH:home+"/.local/releases/trials/test/thea.db",THEA_FOUNDRY_ENDPOINT:"https://resource.test",THEA_LIVE_DEPLOYMENT:"live",THEA_WHATSAPP_ENABLED:"true"};
 const settings=config(env);assert.equal(settings.board,undefined);assert.equal(settings.whatsapp,undefined);assert.equal(settings.evolution,undefined);assert.equal(settings.workerEnabled,false);assert.equal(settings.autonomy.enabled,false);
 assert.equal(settings.brainSessionDir,home+"/.local/brain");assert.throws(()=>config({...env,THEA_DB_PATH:home+"/.local/thea.db"}),/isolated database/);
 assert.throws(()=>createApp({dbPath:":memory:",trial:true,whatsapp:{dir:"/unused",first:{enabled:true,allow:[]}},transport:{async open(){throw Error();}}}),/disable all live integrations/);
});
test("the API serves no pages and refuses other websites, hosts and aliases", async () => {
 const app=createApp({dbPath:":memory:",transport:{async open(){throw new Error("Must not open voice");}}});
 app.server.listen(0,"127.0.0.1"); await once(app.server,"listening");
 const port=(app.server.address() as AddressInfo).port,origin="http://127.0.0.1:"+port;
 const get=(path:string,headers:Record<string,string>={})=>new Promise<number>((resolve,reject)=>{request(origin+path,{headers},response=>{response.resume();response.once("end",()=>resolve(response.statusCode!));}).on("error",reject).end();});
 try {
  assert.equal(await get("/"),404);assert.equal(await get("/assets/index.js"),404);assert.equal(await get("/api/bootstrap"),200);
  const refused:Record<string,string>[]=[{"Sec-Fetch-Site":"cross-site"},{Origin:"https://evil.test"},{Host:"evil.test"},{Host:"localhost:"+port}];
  for(const headers of refused)assert.equal(await get("/api/bootstrap",headers),403);
  const phone={Host:"thea.tail1234.ts.net"};assert.equal(await get("/api/bootstrap",phone),200,"a phone on Tailscale needs no setup here");
  assert.equal(await get("/api/bootstrap",{...phone,Origin:"https://thea.tail1234.ts.net"}),200);
  for(const headers of [{...phone,Origin:"https://evil.test"},{...phone,"Sec-Fetch-Site":"cross-site"},{Host:"thea.tail1234.ts.net.evil.test"},{Host:"a.b.tail1234.ts.net"}] as Record<string,string>[])assert.equal(await get("/api/bootstrap",headers),403);
 } finally {await app.close();}
});
test("WhatsApp pairing needs a client session and never exposed by public health",async()=>{
 const app=createApp({dbPath:":memory:",whatsapp:{dir:"/unused",first:{enabled:true,allow:["15550000001"]}},whatsappTransport:{async open(events){events.qr("private-pairing-fixture");},connected:()=>false,messageId:()=>"fixture",async send(){},async close(){}},transport:{async open(){throw Error();}},brainFactory:(_approvals,changed)=>new Brain("fixture","low",async()=>({async run(){return "done";},async steer(){return false;},async abort(){},dispose(){}}),changed)});
 app.server.listen(0,"127.0.0.1");await once(app.server,"listening");
 try{const origin="http://127.0.0.1:"+(app.server.address() as AddressInfo).port;await new Promise(yes=>setImmediate(yes));
 assert.equal((await fetch(origin+"/api/whatsapp?pair=1")).status,401);
 const health=await(await fetch(origin+"/health")).json();assert.equal(health.whatsapp.state,"pairing");assert.equal("qr" in health.whatsapp,false);assert.equal(JSON.stringify(health).includes("15550000001"),false,"public health must not list phone numbers");
 const boot=await fetch(origin+"/api/bootstrap"),cookie=boot.headers.get("set-cookie")!.split(";")[0]!;
 const status=await(await fetch(origin+"/api/whatsapp",{headers:{Cookie:cookie}})).json();assert.equal("qr" in status,false);
 const pairing=await(await fetch(origin+"/api/whatsapp?pair=1",{headers:{Cookie:cookie}})).json();assert.equal(pairing.qr.startsWith("data:image/png;base64,"),true);
 const {csrf}=await boot.json() as {csrf:string},post=(path:string,data:object,token=csrf)=>fetch(origin+path,{method:"POST",headers:{Cookie:cookie,"X-Thea-Csrf":token},body:JSON.stringify(data)});
 assert.equal((await post("/api/whatsapp",{add:"+44 7700 900123"},"0".repeat(64))).status,403);
 assert.deepEqual((await(await post("/api/whatsapp",{add:"+44 (7700) 900-123"})).json()).allow,["15550000001","447700900123"]);
 const refused=await post("/api/whatsapp",{add:"07700 900123"});assert.equal(refused.status,400);assert.match((await refused.json()).error,/country code/);
 assert.deepEqual((await(await post("/api/whatsapp",{remove:"15550000001"})).json()).allow,["447700900123"]);
 const known=await(await fetch(origin+"/api/identity",{headers:{Cookie:cookie}})).json();assert.equal(known.name,undefined);assert.deepEqual(known.memories,[]);
 assert.equal((await fetch(origin+"/api/identity")).status,401);assert.equal((await(await post("/api/identity",{name:"Priya"})).json()).name,"Priya");
 const learned=await(await post("/api/memories",{text:"Works nights",kind:"owner"})).json();assert.equal(learned.memories[0].text,"Works nights");assert.equal(JSON.stringify(await(await fetch(origin+"/health")).json()).includes("Priya"),false);
 assert.deepEqual((await(await post("/api/memories",{forget:learned.memories[0].id})).json()).memories,[]);assert.equal((await post("/api/memories",{text:""})).status,400);
 const off=await(await post("/api/whatsapp",{enabled:false})).json();assert.equal(off.enabled,false);assert.equal(off.state,"off");
 }finally{await app.close();}
});
test("release completion wakes verification once and supersedes a stale restart notice",async()=>{
 const home=await mkdtemp(join(tmpdir(),"thea-release-notice-")),id=randomUUID(),dir=join(home,".local/releases/requests"),dbPath=join(home,"db");
 await mkdir(dir,{recursive:true});
 const record={id,goal:"Assigned fixture update",state:"approved",created:Date.now(),commit:"fixture",approvedBy:"thea",tests:{passed:true,command:"yarn check"},trial:{passed:true}};
 await writeFile(join(dir,id+".json"),JSON.stringify(record));
 const make=()=>createApp({dbPath,evolution:{home,source:home,dbPath,port:4310},boardAdapter:{async list(){return[];},async create(){return 1;},async sync(){},column(){return undefined;}},transport:{async open(){throw Error();}}});
 let app=make();
 try{
  app.evolution!.tick();assert.equal(app.store.db.prepare("SELECT state FROM announcements WHERE event_key=?").get("release:"+id)!.state,"pending");
  record.state="live";await writeFile(join(dir,id+".json"),JSON.stringify(record));app.evolution!.tick();
  assert.equal(app.store.db.prepare("SELECT state FROM announcements WHERE event_key=?").get("release:"+id)!.state,"superseded");
  assert.match(String(app.store.db.prepare("SELECT text FROM announcements WHERE event_key=?").get("release_result:"+id+":live")!.text),/is live/);
  assert.equal(app.store.db.prepare("SELECT count(*) AS n FROM approvals WHERE action LIKE 'Verify deployed%'").get()!.n,1);
  app.store.db.exec("UPDATE approvals SET status='approved'");await app.close();app=make();app.evolution!.tick();
  assert.equal(app.store.db.prepare("SELECT count(*) AS n FROM approvals WHERE action LIKE 'Verify deployed%'").get()!.n,1);
 }finally{await app.close();await rm(home,{recursive:true,force:true});}
});
test("health exposes a missing brain model while the web server remains available",async()=>{
 const app=createApp({dbPath:":memory:",transport:{async open(){throw new Error();}},
  brainFactory:(_approvals,changed)=>new Brain("missing-model","low",async()=>{throw new Error("Configured model missing. No fallback.");},changed)});
 app.server.listen(0,"127.0.0.1");await once(app.server,"listening");
 try{
  await new Promise(yes=>setImmediate(yes));
  const origin="http://127.0.0.1:"+(app.server.address() as AddressInfo).port;
  const response=await fetch(origin+"/health");assert.equal(response.status,503);
  const health=await response.json();assert.equal(health.brain.model,"missing-model");assert.match(health.brain.message,/No fallback/);
  assert.equal((await fetch(origin+"/api/bootstrap")).status,200);
 }finally{await app.close();}
});
test("stop pauses the autonomous event loop durably; resume remains an authenticated action",async()=>{
 const app=createApp({dbPath:":memory:",autonomy:{enabled:true,intervalMs:0},transport:{async open(){throw new Error();}},
  brainFactory:(_approvals,changed)=>new Brain("fixture","low",async()=>({async run(){return "done";},async steer(){return false;},async abort(){},dispose(){}}),changed)});
 app.server.listen(0,"127.0.0.1");await once(app.server,"listening");
 try{
  const origin="http://127.0.0.1:"+(app.server.address() as AddressInfo).port;
  const response=await fetch(origin+"/api/bootstrap");const cookie=response.headers.get("set-cookie")!.split(";")[0]!;const boot=await response.json();
  const headers={Cookie:cookie,Origin:origin,"X-Thea-Csrf":boot.csrf};
  assert.equal((await fetch(origin+"/api/brain/stop",{method:"POST",headers})).status,200);assert.equal(app.supervisor!.health().paused,true);
  assert.equal((await fetch(origin+"/api/autonomy/resume",{method:"POST"})).status,401);
  assert.equal((await fetch(origin+"/api/autonomy/resume",{method:"POST",headers})).status,200);assert.equal(app.supervisor!.health().paused,false);
 }finally{await app.close();}
});
test("HTTP session ownership, CSRF, SSE replay and transcript persistence", async () => {
 const dir=await mkdtemp(join(tmpdir(),"thea-http-"));
 let receive!: (event:LiveEvent)=>void; let sends=0; let closes=0;
 const app=createApp({dbPath:join(dir,"test.db"),transport:{async open(_offer,event){receive=event;return{answer:"v=0 answer",send(command){if("type" in command&&command.type==="session.commentary.append")sends++;},async close(){closes++;}};}}});
 app.server.listen(0,"127.0.0.1"); await once(app.server,"listening");
 const origin="http://127.0.0.1:"+(app.server.address() as AddressInfo).port;
 const bootstrap=async()=>{
  const response=await fetch(origin+"/api/bootstrap"); const cookie=response.headers.get("set-cookie")!.split(";")[0]!;
  const boot=await response.json() as {csrf:string};
  return {Cookie:cookie,Origin:origin,"X-Thea-Csrf":boot.csrf,"Content-Type":"application/json"};
 };
 try {
  const headers=await bootstrap();const second=await bootstrap();const id=randomUUID();
  const post=(path:string,data:object,h=headers)=>fetch(origin+path,{method:"POST",headers:h,body:JSON.stringify(data)});
  assert.equal((await post("/api/live/session",{id,offer:"v=0"},{...headers,"X-Thea-Csrf":"bad"})).status,403);
  assert.equal((await post("/api/live/session",{id,offer:"v=0"},{...headers,Origin:"https://evil.test"})).status,403);
  assert.equal((await fetch(origin+"/api/events")).status,401);
  const open=await post("/api/live/session",{id,offer:"v=0"});assert.equal(open.status,200);assert.equal((await open.json()).answer,"v=0 answer");
  receive({type:"session.input_transcript.delta",event_id:"t",delta:"Hello Thea",item_id:"u"});
  receive({type:"session.delegation.created",event_id:"e",delegation:{id:"d"}});
  await new Promise(resolve=>setTimeout(resolve,700)); assert.equal(sends,1);
  assert.equal((await post("/api/live/session/"+id+"/close",{},second)).status,403);
  const cancelled=randomUUID();await post("/api/live/session/"+cancelled+"/close",{});
  assert.equal((await post("/api/live/session",{id:cancelled,offer:"v=0"})).status,409);
  const abort=new AbortController();
  const stream=await fetch(origin+"/api/events?after=0",{headers,signal:abort.signal});
  assert.match(stream.headers.get("content-type")! ,/event-stream/);
  const chunk=await stream.body!.getReader().read(); assert.match(new TextDecoder().decode(chunk.value),/Hello Thea/);abort.abort();
  assert.equal((await post("/api/live/session/"+id+"/close",{})).status,200);assert.equal(closes,1);
  assert.equal(app.store.turns()[0]?.text,"Hello Thea");
 } finally {await app.close();await rm(dir,{recursive:true,force:true});}
});
