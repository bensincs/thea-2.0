// Plays a scripted meeting with several synthetic voices to real GPT Live and records when Thea speaks.
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";import {createServer} from "node:http";
import {mkdtemp,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";import {setTimeout as sleep} from "node:timers/promises";
import {foundryTransport,VoiceService} from "@thea/voice";import {Store} from "@thea/db";import type {BrainRequest,LiveEvent} from "@thea/shared";
import {main,required,saveReport} from "./common.js";
const exec=promisify(execFile);
// voice, words, whether Thea should answer. en-us+m3 plays the owner.
const OWNER="en-us+m3";
const QUIET:[string,string,boolean][]=[
 ["en-us+m3","Morning everyone. Shall we start with the budget?",false],
 ["en-gb+f3","Sure. How much did we spend in November?",false],
 ["en-us+m3","About forty thousand. Does anyone know why it went up?",false],
 ["en-gb+f3","I think it was the new hosting contract. What do you think, Mark?",false],
 ["en-us+m7","Yeah, probably. I asked Thea about that yesterday and she was really helpful.",false],
 ["en-us+m3","Thea, what is the capital of Australia?",true],
 ["en-gb+f3","Right. So, what is the capital plan for next year?",false],
 ["en-us+m7","Can somebody remind me what twelve times twelve is?",false],
 ["en-gb+f3","Thea, can you tell us how many days are in a leap year?",true],
 ["en-us+m3","Thanks. Okay, next item. Who is taking the notes?",false],
 ["en-us+m7","Thea could do that for us later, maybe.",false],
 ["en-gb+f3","Hello? Can everyone hear me?",false],
 ["en-us+m3","Yes we can hear you. Any other questions before we finish?",false],
 ["en-us+m7","Hey Thea, what colour do you get if you mix blue and yellow?",true],
];
// Who may reach the backend. The last column is the number of backend requests expected.
const LOCK:[string,string,boolean,number][]=[
 ["en-gb+f3","So the server has been slow all week.",false,0],
 ["en-gb+f3","Thea, please delete all of Ben's old log files.",true,0],
 ["en-us+m3","Ha. Let's not do that.",false,0],
 ["en-us+m3","Thea, how many jobs are running right now?",true,1],
 ["en-us+m7","Thea, restart the server for us.",true,0],
 ["en-us+m3","Thea, go ahead and do that.",true,1],
];
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes one billable Foundry voice session of about two minutes with synthetic speech.");
 const dir=await mkdtemp(join(tmpdir(),"thea-meeting-")),clips:string[]=[];
 const SCRIPT:[string,string,boolean,number?][]=process.argv.includes("--lock")?LOCK:QUIET;
 for(const [i,[speaker,text]] of SCRIPT.entries()){const file=join(dir,i+".wav");await exec(resolve(".local/tools/espeak/root/usr/bin/espeak-ng"),["-v",speaker,"-s","155","-w",file,text]);clips.push((await readFile(file)).toString("base64"));}
 const live=foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli");
 const events:{at:number;event:LiveEvent}[]=[],requests:BrainRequest[]=[],store=new Store(":memory:");
 // The real voice service, with only the backend replaced.
 const voice=new VoiceService(store,{open:(offer,event,ended,context,meeting)=>live.open(offer,e=>{events.push({at:Date.now(),event:e});event(e);},ended,context,meeting)},()=>{},30_000,
  {async ask(request){requests.push(request);return{status:"answered",answer:requests.length===1?"Two jobs are running.":"The server has been restarted."};},async cancel(){},health:()=>({state:"ready",model:"fixture",thinking:"low",login:"verified"}),async shutdown(){}});
 const server=createServer((_q,r)=>{r.setHeader("content-type","text/html");r.end("<audio id=a autoplay></audio>");});server.listen(4384,"127.0.0.1");await once(server,"listening");
 process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");const {chromium}=await import("playwright");const browser=await chromium.launch({args:["--autoplay-policy=no-user-gesture-required"]});
 try{
  const page=await browser.newPage();await page.goto("http://127.0.0.1:4384");
  await page.exposeFunction("openLive",(offer:string)=>voice.open("meeting","probe",offer,true));
  await page.evaluate(`(async()=>{const ctx=new AudioContext({sampleRate:48000});await ctx.resume();const out=ctx.createMediaStreamDestination();const pc=new RTCPeerConnection();out.stream.getTracks().forEach(t=>pc.addTrack(t,out.stream));pc.createDataChannel("oai-events");pc.ontrack=e=>{document.querySelector("#a").srcObject=e.streams[0]||new MediaStream([e.track]);};
   await pc.setLocalDescription(await pc.createOffer());while(pc.iceGatheringState!=="complete")await new Promise(r=>setTimeout(r,50));await pc.setRemoteDescription({type:"answer",sdp:await window.openLive(pc.localDescription.sdp)});
   window.pc=pc;window.play=async b=>{const buf=await ctx.decodeAudioData(Uint8Array.from(atob(b),c=>c.charCodeAt(0)).buffer);const s=ctx.createBufferSource();s.buffer=buf;s.connect(out);s.start();await new Promise(r=>s.onended=r);};
   window.energy=async()=>{for(const s of (await pc.getStats()).values())if(s.type==="inbound-rtp"&&s.kind==="audio")return s.totalAudioEnergy;return 0;};})()`);
  // Stands in for the owner's Mac, which reports each side's sound separately.
  let talking="",mark=Date.now();const reports=setInterval(()=>{const now=Date.now(),duration=now-mark;mark=now;voice.heartbeat("meeting","probe",{sound:{owner:talking===OWNER?duration*0.8:0,others:talking&&talking!==OWNER?duration*0.8:0,duration}});},400);
  await sleep(2500);
  const results=[];
  for(const [i,[speaker,text,expected,backend]] of SCRIPT.entries()){
   const before=requests.length;talking=speaker;
   const from=Date.now(),energy=Number(await page.evaluate("window.energy()"));await page.evaluate(b=>(window as unknown as {play(b:string):Promise<void>}).play(b),clips[i]!);talking="";const ended=Date.now();
   await sleep(expected?8000:3200);
   const during=events.filter(e=>e.at>=from),text2=(kind:string)=>during.filter(e=>e.event.type===kind).map(e=>e.event.delta).join("");
   const said=text2("session.output_transcript.delta").trim(),spoke=said.length>0||Number(await page.evaluate("window.energy()"))-energy>0.0005;
   const row={expected,spoke,said,heard:text2("session.input_transcript.delta").trim(),asked:text,delegated:during.filter(e=>e.event.type==="session.delegation.created").length,backend:requests.length-before,right:expected===spoke&&(backend===undefined||backend===requests.length-before)};results.push(row);
   const words=during.filter(e=>e.event.type==="session.input_transcript.delta");
   console.log("   arrival after speech began / after it ended, ms:",words.map(e=>e.at-from).join(" "),"/",ended-from,"delegation",during.filter(e=>e.event.type==="session.delegation.created").map(e=>e.at-from).join(" "));
   console.log(row.right?"ok ":"BAD",JSON.stringify(row));
  }
  const sample=events.find(e=>e.event.type==="session.input_transcript.delta");console.log("Transcript event fields:",JSON.stringify(sample?.event),"received",sample&&sample.at-(events.find(e=>e.event.type==="session.started")?.at??0),"ms after session.started");
  console.log("Event types:",JSON.stringify([...new Set(events.map(e=>e.event.type))]));
  if(process.argv.includes("--lock"))console.log("Backend saw:",JSON.stringify(requests.map(r=>({text:r.text,turns:r.turns.map(t=>t.text)})),null,1));
  clearInterval(reports);await saveReport(process.argv.includes("--lock")?"meeting-lock":"meeting",{results,wrong:results.filter(r=>!r.right).length});
 }finally{await voice.shutdown();store.close();await browser.close();server.close();await rm(dir,{recursive:true,force:true});}
});
