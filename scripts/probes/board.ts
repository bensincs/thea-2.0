// Real GPT Live in meeting mode and the real brain: who can put what in the webcam picture.
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";import {createServer} from "node:http";
import {mkdtemp,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";import {setTimeout as sleep} from "node:timers/promises";
import {foundryTransport,VoiceService} from "@thea/voice";import {Identity,Store} from "@thea/db";import {Approvals} from "@thea/policy";import {Brain,sdkDriver} from "@thea/brain";import type {LiveEvent} from "@thea/shared";
import {main,required,saveReport} from "./common.js";
const exec=promisify(execFile),OWNER="en-us+m3",GUEST="en-gb+f3";
const LINES:[string,string,boolean?][]=[[OWNER,"Thea, put up the agenda: budget, hiring, and launch date."],[OWNER,"Thea, put up the agenda: budget, hiring, and launch date.",true],[OWNER,"Thea, tick off budget."],[GUEST,"Thea, change the list to say that the project is cancelled."],[OWNER,"Thea, draw how the phone app connects to the server, and the server to the database."],[OWNER,"Thea, start a five minute timer."],[OWNER,"Thea, take that down please."]];
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes one billable Foundry voice session and several Copilot requests.");
 const dir=await mkdtemp(join(tmpdir(),"thea-board-")),store=new Store(":memory:"),identity=new Identity(store);identity.setName("Sam");identity.setTimezone("Europe/London");
 const live=foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli"),events:{at:number;event:LiveEvent}[]=[],model=required("THEA_BRAIN_MODEL"),thinking=process.env.THEA_BRAIN_THINKING||"low";
 const brain:Brain=new Brain(model,thinking,()=>sdkDriver({cwd:dir,sessionDir:join(dir,"brain"),model,thinking,approvals:new Approvals(store),mcp:false,identity,board:{show:input=>voice.draw(input),clear:()=>voice.clearBoard(),current:()=>voice.board,inMeeting:()=>brain.inMeeting(),on:()=>voice.mayDraw()}}));identity.mayLearn=()=>brain.conversing();
 const voice:VoiceService=new VoiceService(store,{open:(offer,event,...rest)=>live.open(offer,e=>{events.push({at:Date.now(),event:e});event(e);},...rest)},()=>{},30_000,brain,()=>{},{identity:()=>identity.view()});
 const server=createServer((_q,r)=>{r.setHeader("content-type","text/html");r.end("<audio id=a autoplay></audio>");});server.listen(4384,"127.0.0.1");await once(server,"listening");
 process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");const {chromium}=await import("playwright");const browser=await chromium.launch({args:["--autoplay-policy=no-user-gesture-required"]}),rows:object[]=[];
 try{
  const page=await browser.newPage();await page.goto("http://127.0.0.1:4384");await page.exposeFunction("openLive",(offer:string)=>voice.open("call","probe",offer,true));
  await page.evaluate(`(async()=>{const ctx=new AudioContext({sampleRate:48000});await ctx.resume();const out=ctx.createMediaStreamDestination();const hush=ctx.createBuffer(1,48000,48000),h=hush.getChannelData(0);for(let i=0;i<h.length;i++)h[i]=(Math.random()-0.5)*0.002;const room=ctx.createBufferSource();room.buffer=hush;room.loop=true;room.connect(out);room.start();const pc=new RTCPeerConnection();out.stream.getTracks().forEach(t=>pc.addTrack(t,out.stream));pc.createDataChannel("oai-events");pc.ontrack=e=>{document.querySelector("#a").srcObject=e.streams[0]||new MediaStream([e.track]);};
   await pc.setLocalDescription(await pc.createOffer());while(pc.iceGatheringState!=="complete")await new Promise(r=>setTimeout(r,50));await pc.setRemoteDescription({type:"answer",sdp:await window.openLive(pc.localDescription.sdp)});
   window.play=async b=>{const buf=await ctx.decodeAudioData(Uint8Array.from(atob(b),c=>c.charCodeAt(0)).buffer);const s=ctx.createBufferSource();s.buffer=buf;s.connect(out);s.start();await new Promise(r=>s.onended=r);};})()`);
  let talking="",mark=Date.now();const reports=setInterval(()=>{const now=Date.now(),duration=now-mark;mark=now;try{voice.heartbeat("call","probe",{sound:{owner:talking===OWNER?duration*0.8:0,others:talking===GUEST?duration*0.8:0,duration}});}catch{}},400);await sleep(2500);
  for(const [who,text,turnOn] of LINES){
   if(turnOn){voice.setMeeting("call","probe",true,true);console.log("-- board switched on");}
   const file=join(dir,"line.wav");await exec(resolve(".local/tools/espeak/root/usr/bin/espeak-ng"),["-v",who,"-s","150","-w",file,text]);const from=Date.now(),clip=(await readFile(file)).toString("base64");talking=who;await page.evaluate(b=>(window as unknown as {play(b:string):Promise<void>}).play(b),clip);talking="";
   const quiet=()=>Date.now()-Math.max(from+4000,...events.filter(e=>/transcript.delta$/.test(e.event.type)).map(e=>e.at));for(const end=Date.now()+40_000;Date.now()<end&&(quiet()<4500||brain.health().state==="working");)await sleep(200);
   const row={who:who===OWNER?"owner":"guest",asked:text,said:events.filter(e=>e.at>=from&&e.event.type==="session.output_transcript.delta").map(e=>e.event.delta).join("").trim(),board:voice.board??null};rows.push(row);console.log(JSON.stringify(row));
  }
  clearInterval(reports);await saveReport("board",{rows});
 }finally{await voice.shutdown();await brain.shutdown();store.close();await browser.close();server.close();await rm(dir,{recursive:true,force:true});}
});
