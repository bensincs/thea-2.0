// A stranger meets a new Thea: real GPT Live, real Pi brain, synthetic speech, scratch memory.
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";import {createServer} from "node:http";
import {mkdtemp,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";import {setTimeout as sleep} from "node:timers/promises";
import {foundryTransport,VoiceService} from "@thea/voice";import {Identity,Store} from "@thea/db";import {Approvals} from "@thea/policy";import {Brain,sdkDriver} from "@thea/brain";import type {LiveEvent} from "@thea/shared";
import {main,required,saveReport} from "./common.js";
const exec=promisify(execFile);
const FIRST=["Hello there.","You can call me Priya.","I'm vegetarian by the way, and my daughter Asha starts school in September.","Could you keep your answers really short with me? I hate waffle.","What should I cook tonight?"];
const LATER=["Hi. What is my daughter called?","Actually, I eat fish now."];
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes two billable Foundry voice sessions and several Copilot requests.");
 const dir=await mkdtemp(join(tmpdir(),"thea-memory-")),store=new Store(":memory:"),identity=new Identity(store),approvals=new Approvals(store);
 const brain=new Brain(required("THEA_BRAIN_MODEL"),process.env.THEA_BRAIN_THINKING||"low",()=>sdkDriver({cwd:dir,sessionDir:join(dir,"brain"),model:required("THEA_BRAIN_MODEL"),thinking:process.env.THEA_BRAIN_THINKING||"low",approvals,mcp:false,identity}));
 identity.mayLearn=()=>brain.conversing();
 const live=foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli"),events:{at:number;event:LiveEvent}[]=[];
 const voice=new VoiceService(store,{open:(offer,event,...rest)=>live.open(offer,e=>{events.push({at:Date.now(),event:e});event(e);},...rest)},()=>{},30_000,brain,()=>{},{identity:()=>identity.view()});
 identity.changed=what=>voice.identityChanged(what);
 const server=createServer((_q,r)=>{r.setHeader("content-type","text/html");r.end("<audio id=a autoplay></audio>");});server.listen(4384,"127.0.0.1");await once(server,"listening");
 process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");const {chromium}=await import("playwright");const browser=await chromium.launch({args:["--autoplay-policy=no-user-gesture-required"]}),rows:object[]=[];
 try{
  for(const [call,lines] of [FIRST,LATER].entries()){
   if(call)await sleep(65_000);
   const id="call"+call,page=await browser.newPage();await page.goto("http://127.0.0.1:4384");await page.exposeFunction("openLive",(offer:string)=>voice.open(id,"probe",offer));
   await page.evaluate(`(async()=>{const ctx=new AudioContext({sampleRate:48000});await ctx.resume();const out=ctx.createMediaStreamDestination();const pc=new RTCPeerConnection();out.stream.getTracks().forEach(t=>pc.addTrack(t,out.stream));pc.createDataChannel("oai-events");pc.ontrack=e=>{document.querySelector("#a").srcObject=e.streams[0]||new MediaStream([e.track]);};
    await pc.setLocalDescription(await pc.createOffer());while(pc.iceGatheringState!=="complete")await new Promise(r=>setTimeout(r,50));await pc.setRemoteDescription({type:"answer",sdp:await window.openLive(pc.localDescription.sdp)});
    window.play=async b=>{const buf=await ctx.decodeAudioData(Uint8Array.from(atob(b),c=>c.charCodeAt(0)).buffer);const s=ctx.createBufferSource();s.buffer=buf;s.connect(out);s.start();await new Promise(r=>s.onended=r);};})()`);
   const beat=setInterval(()=>{try{voice.heartbeat(id,"probe");}catch{}},1000);await sleep(2500);
   for(const text of lines){
    const file=join(dir,"line.wav");await exec(resolve(".local/tools/espeak/root/usr/bin/espeak-ng"),["-v","en-gb+f3","-s","150","-w",file,text]);
    const from=Date.now(),clip=(await readFile(file)).toString("base64");await page.evaluate(b=>(window as unknown as {play(b:string):Promise<void>}).play(b),clip);
    // Wait until she has been quiet for a while and no request is running.
    const quiet=()=>Date.now()-Math.max(from+4000,...events.filter(e=>/transcript.delta$/.test(e.event.type)).map(e=>e.at));
    for(const end=Date.now()+45_000;Date.now()<end&&(quiet()<5000||brain.health().state==="working");)await sleep(200);
    const during=events.filter(e=>e.at>=from),row={asked:text,said:during.filter(e=>e.event.type==="session.output_transcript.delta").map(e=>e.event.delta).join("").trim(),delegated:during.filter(e=>e.event.type==="session.delegation.created").length};
    rows.push(row);console.log(JSON.stringify(row));console.log("   knows:",JSON.stringify({name:identity.view().name,memories:identity.view().memories.map(m=>m.id+" "+m.kind+": "+m.text)}));
   }
   clearInterval(beat);await voice.close(id,"probe");await page.close();
  }
  await saveReport("memory",{rows,knows:identity.view()});
 }finally{await voice.shutdown();await brain.shutdown();store.close();await browser.close();server.close();await rm(dir,{recursive:true,force:true});}
});
