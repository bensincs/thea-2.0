// Moves a real GPT Live call between two clients. The first never hangs up, as if it had frozen.
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";import {createServer} from "node:http";
import {mkdtemp,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";import {setTimeout as sleep} from "node:timers/promises";
import {foundryTransport,VoiceService} from "@thea/voice";import {Store} from "@thea/db";import type {BrainResult,LiveEvent} from "@thea/shared";
import {main,required,saveReport} from "./common.js";
const exec=promisify(execFile);
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes two billable Foundry voice sessions.");
 const dir=await mkdtemp(join(tmpdir(),"thea-move-")),store=new Store(":memory:"),live=foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli");
 const events:{call:number;at:number;event:LiveEvent}[]=[];let calls=0,answer:((r:BrainResult)=>void)|undefined,closedIn=0,confirmed:unknown;
 const voice=new VoiceService(store,{async open(offer,event,...rest){const call=++calls;const connection=await live.open(offer,e=>{events.push({call,at:Date.now(),event:e});event(e);},...rest);return{...connection,async close(){const from=Date.now(),result=await connection.close();if(call===1){confirmed=result;closedIn=Date.now()-from;}return result;}};}},()=>{},30_000,
  {ask:()=>new Promise(yes=>{answer=yes;}),async cancel(){},health:()=>({state:"ready",model:"fixture",thinking:"low",login:"verified"}),async shutdown(){}});
 const server=createServer((_q,r)=>{r.setHeader("content-type","text/html");r.end("<audio id=a autoplay></audio>");});server.listen(4384,"127.0.0.1");await once(server,"listening");
 process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");const {chromium}=await import("playwright");const browser=await chromium.launch({args:["--autoplay-policy=no-user-gesture-required"]});
 const clip=async(text:string)=>{const file=join(dir,"line.wav");await exec(resolve(".local/tools/espeak/root/usr/bin/espeak-ng"),["-v","en-gb+f3","-s","150","-w",file,text]);return(await readFile(file)).toString("base64");};
 const client=async(id:string,device:"mac"|"iphone",move:boolean)=>{const page=await browser.newPage();await page.goto("http://127.0.0.1:4384");await page.exposeFunction("openLive",(offer:string)=>voice.open(id,id,offer,false,{device,move}));
  await page.evaluate(`(async()=>{const ctx=new AudioContext({sampleRate:48000});await ctx.resume();const out=ctx.createMediaStreamDestination();/* A real microphone is never perfectly silent, and the service waits for sound. */const hush=ctx.createBuffer(1,48000,48000),h=hush.getChannelData(0);for(let i=0;i<h.length;i++)h[i]=(Math.random()-0.5)*0.002;const room=ctx.createBufferSource();room.buffer=hush;room.loop=true;room.connect(out);room.start();const pc=window.pc=new RTCPeerConnection();out.stream.getTracks().forEach(t=>pc.addTrack(t,out.stream));pc.createDataChannel("oai-events");pc.ontrack=e=>{document.querySelector("#a").srcObject=e.streams[0]||new MediaStream([e.track]);};
   await pc.setLocalDescription(await pc.createOffer());while(pc.iceGatheringState!=="complete")await new Promise(r=>setTimeout(r,50));await pc.setRemoteDescription({type:"answer",sdp:await window.openLive(pc.localDescription.sdp)});
   window.play=async b=>{const buf=await ctx.decodeAudioData(Uint8Array.from(atob(b),c=>c.charCodeAt(0)).buffer);const s=ctx.createBufferSource();s.buffer=buf;s.connect(out);s.start();await new Promise(r=>s.onended=r);};
   window.state=async()=>{let energy=0,packets=0;for(const s of (await pc.getStats()).values())if(s.type==="inbound-rtp"&&s.kind==="audio"){energy=s.totalAudioEnergy;packets=s.packetsReceived;}return{energy,packets,connection:pc.connectionState};};})()`);
  return{page,play:async(text:string)=>{const b=await clip(text);await page.evaluate(x=>(window as unknown as {play(b:string):Promise<void>}).play(x),b);},state:()=>page.evaluate("window.state()") as Promise<{energy:number;packets:number;connection:string}>};};
 const beat=setInterval(()=>{const id=voice.status.session;if(id)try{voice.heartbeat(id,id);}catch{}},1000);
 try{
  const mac=await client("mac","mac",false),started=Date.now();await sleep(2000);
  // Talk early: the service drops a call whose first minute is silent.
  const until=async(test:()=>boolean|Promise<boolean>,ms:number,what:string)=>{for(const end=Date.now()+ms;Date.now()<end;await sleep(200))if(await test())return;throw new Error("Timed out: "+what+" "+JSON.stringify({state:await mac.state(),events:events.map(e=>e.event.type).slice(-6)}));};
  await until(async()=>(await mac.state()).connection==="connected",15_000,"first call connecting");
  await mac.play("Hello Thea. Tell me a very short joke.");await sleep(6000);console.log("first call works:",JSON.stringify(await mac.state()));
  while(Date.now()-started<52_000){await sleep(4000);}
  await mac.play("Can you check whether last night's build passed?");await sleep(6000);console.log("backend was asked:",!!answer);
  const from=Date.now(),phone=await client("phone","iphone",true),silent=Date.now()-from;
  const at=await mac.state(),heard=events.filter(e=>e.call===1).length;await mac.play("Thea, can you still hear me on this one? What is two plus two?");await sleep(5000);const after=await mac.state();
  const old={closeConfirmed:confirmed,closeMs:closedIn,before:at,after,newEvents:events.filter(e=>e.call===1).length-heard};console.log("old call, never hung up:",JSON.stringify(old));
  answer?.({status:"answered",answer:"Last night's build passed, with all 412 tests green."});await sleep(12_000);
  console.log("new call events:",JSON.stringify(events.filter(e=>e.call===2).map(e=>({at:e.at-from,type:e.event.type,...(/error|appended/.test(e.event.type)?{event:e.event}:{})})).slice(0,20)),"sound:",JSON.stringify(await phone.state()));
  const said=events.filter(e=>e.call===2&&e.event.type==="session.output_transcript.delta").map(e=>e.event.delta).join("");console.log("new call said:",said);
  await phone.play("What was I asking you about?");await sleep(8000);const later=events.filter(e=>e.call===2&&e.event.type==="session.output_transcript.delta").map(e=>e.event.delta).join("").slice(said.length);console.log("and remembers:",later,"| move took",silent,"ms | live on",voice.status.device);
  await saveReport("move",{old,silent,said,later});
 }finally{clearInterval(beat);await voice.shutdown();store.close();await browser.close();server.close();await rm(dir,{recursive:true,force:true});}
});
