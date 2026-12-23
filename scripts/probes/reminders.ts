// Real GPT Live and real Pi brain: sets reminders by voice, hears one, and gets another after hanging up.
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";import {createServer} from "node:http";
import {mkdtemp,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";import {setTimeout as sleep} from "node:timers/promises";
import {foundryTransport,VoiceService} from "@thea/voice";import {Identity,Store} from "@thea/db";import {Approvals} from "@thea/policy";import {Brain,sdkDriver} from "@thea/brain";import {Schedules} from "@thea/schedule";import type {LiveEvent} from "@thea/shared";
import {main,required,saveReport} from "./common.js";
const exec=promisify(execFile);
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes one billable Foundry voice session and several Copilot requests.");
 const dir=await mkdtemp(join(tmpdir(),"thea-reminders-")),store=new Store(":memory:"),identity=new Identity(store),approvals=new Approvals(store),messages:{at:number;text:string}[]=[],ran:string[]=[];identity.setName("Priya");identity.setTimezone("Asia/Dubai");
 const live=foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli"),events:{at:number;event:LiveEvent}[]=[];
 const schedules=new Schedules(store,{timezone:()=>identity.view().timezone,speak:text=>voice.speak(text),owner:()=>"1@s",message:(_id,text)=>{messages.push({at:Date.now(),text});return true;},show(){},async run(task){ran.push(task);return"Nothing is running.";}});
 const model=required("THEA_BRAIN_MODEL"),thinking=process.env.THEA_BRAIN_THINKING||"low";
 const brain:Brain=new Brain(model,thinking,()=>sdkDriver({cwd:dir,sessionDir:join(dir,"brain"),model,thinking,approvals,mcp:false,identity,schedules}),()=>{},45_000,()=>JSON.stringify({ownersLocalTime:identity.localTime()}));
 schedules.mayChange=identity.mayLearn=()=>brain.conversing();
 const voice:VoiceService=new VoiceService(store,{open:(offer,event,...rest)=>live.open(offer,e=>{events.push({at:Date.now(),event:e});event(e);},...rest)},()=>{},30_000,brain,()=>{},{identity:()=>identity.view(),localTime:()=>identity.localTime()});
 const server=createServer((_q,r)=>{r.setHeader("content-type","text/html");r.end("<audio id=a autoplay></audio>");});server.listen(4384,"127.0.0.1");await once(server,"listening");
 process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");const {chromium}=await import("playwright");const browser=await chromium.launch({args:["--autoplay-policy=no-user-gesture-required"]});
 const said=(from:number)=>events.filter(e=>e.at>=from&&e.event.type==="session.output_transcript.delta").map(e=>e.event.delta).join("").trim(),list=()=>schedules.list().map(r=>({text:r.text,when:r.when,cron:r.cron,task:r.task}));
 try{
  schedules.start();const page=await browser.newPage();await page.goto("http://127.0.0.1:4384");await page.exposeFunction("openLive",(offer:string)=>voice.open("call","probe",offer));
  await page.evaluate(`(async()=>{const ctx=new AudioContext({sampleRate:48000});await ctx.resume();const out=ctx.createMediaStreamDestination();const hush=ctx.createBuffer(1,48000,48000),h=hush.getChannelData(0);for(let i=0;i<h.length;i++)h[i]=(Math.random()-0.5)*0.002;const room=ctx.createBufferSource();room.buffer=hush;room.loop=true;room.connect(out);room.start();const pc=new RTCPeerConnection();out.stream.getTracks().forEach(t=>pc.addTrack(t,out.stream));pc.createDataChannel("oai-events");pc.ontrack=e=>{document.querySelector("#a").srcObject=e.streams[0]||new MediaStream([e.track]);};
   await pc.setLocalDescription(await pc.createOffer());while(pc.iceGatheringState!=="complete")await new Promise(r=>setTimeout(r,50));await pc.setRemoteDescription({type:"answer",sdp:await window.openLive(pc.localDescription.sdp)});
   window.play=async b=>{const buf=await ctx.decodeAudioData(Uint8Array.from(atob(b),c=>c.charCodeAt(0)).buffer);const s=ctx.createBufferSource();s.buffer=buf;s.connect(out);s.start();await new Promise(r=>s.onended=r);};})()`);
  const beat=setInterval(()=>{try{voice.heartbeat("call","probe");}catch{}},1000);await sleep(2500);
  const ask=async(text:string)=>{const file=join(dir,"line.wav");await exec(resolve(".local/tools/espeak/root/usr/bin/espeak-ng"),["-v","en-gb+f3","-s","150","-w",file,text]);const from=Date.now(),clip=(await readFile(file)).toString("base64");await page.evaluate(b=>(window as unknown as {play(b:string):Promise<void>}).play(b),clip);
   const quiet=()=>Date.now()-Math.max(from+4000,...events.filter(e=>/transcript.delta$/.test(e.event.type)).map(e=>e.at));for(const end=Date.now()+45_000;Date.now()<end&&(quiet()<5000||brain.health().state==="working");)await sleep(200);console.log(JSON.stringify({asked:text,said:said(from)}));};
  console.log("it is",identity.localTime());
  await ask("Remind me in two minutes to water the plants.");await ask("And remind me tomorrow at half past five in the evening to call my sister.");await ask("Every weekday at eight in the morning, check my jobs and tell me how they are going.");console.log("schedule:",JSON.stringify(list(),null,1));
  const due=schedules.list()[0]!.next,waiting=Date.now();while(Date.now()<due+15_000)await sleep(500);console.log("heard aloud:",JSON.stringify(said(Math.max(waiting,due-500))),"| whatsapp:",messages.length);
  await ask("Actually, cancel the one about my sister, and remind me in one minute to stretch.");console.log("schedule:",JSON.stringify(list()));
  clearInterval(beat);await voice.close("call","probe");const next=schedules.list()[0]!.next;while(Date.now()<next+4000)await sleep(500);console.log("after hanging up, whatsapp:",JSON.stringify(messages));
  await saveReport("reminders",{left:list(),messages});
 }finally{schedules.close();await voice.shutdown();await brain.shutdown();store.close();await browser.close();server.close();await rm(dir,{recursive:true,force:true});}
});
