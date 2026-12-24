// Isolated API for checking the Mac client: real Foundry voice, fixture brain and board, scratch database.
import {once} from "node:events";import {mkdtemp,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";
import {createApp} from "../../apps/server/src/app.js";import {foundryTransport} from "@thea/voice";import {marker,type BoardTask} from "@thea/vikunja";
import {main,required} from "./common.js";
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run serves an isolated API on 4383. Billable Foundry voice starts only when a client connects.");
 const dir=await mkdtemp(join(tmpdir(),"thea-mac-")),tasks:BoardTask[]=[];
 const app=createApp({dbPath:join(dir,"test.db"),whatsapp:{dir,first:{enabled:true,allow:["447700900123"]}},whatsappTransport:{async open(events){events.qr("fixture");},connected:()=>false,messageId:()=>"fixture",async send(){},async close(){}},
  repos:{fixture:dir},voicePolicy:{rotateMs:75000},autonomy:{enabled:true,intervalMs:0},
  boardAdapter:{async list(){return tasks;},async create(job){const id=tasks.length+1;tasks.push({id,title:job.title,description:marker(job.id)+"\n"+job.prompt,project_id:1,done:false});return id;},async sync(){},column(){return undefined;}},
  transport:foundryTransport(required("THEA_FOUNDRY_ENDPOINT"),required("THEA_LIVE_DEPLOYMENT"),process.env.THEA_AZURE_CREDENTIAL||"azure-cli"),
  backups:{source:{home:dir,dbPath:join(dir,"test.db")},defaults:{},vault:()=>{throw new Error("fixture");}},
  live:{defaults:{foundryEndpoint:"https://example.openai.azure.com",voiceModel:"gpt-live-1.2",azureSignIn:"azure-cli",voiceIdleMinutes:2,brainModel:"gpt-6-luna",brainThinking:"low",workersEnabled:true,workerModel:"gpt-6.1-sol",workerThinking:"high",workerLimit:2,autonomyEnabled:true,autonomyPerHour:120},accounts: async () => [{ id: "github-copilot", name: "GitHub Copilot", models: ["gpt-6-luna","gpt-6.1-sol"].map(id => ({ id: "github-copilot/" + id, name: id })) }, { id: "anthropic", name: "Anthropic", models: [{ id: "anthropic/claude-opus-5.5", name: "Claude Opus 5.5" }, { id: "anthropic/claude-haiku-5.5", name: "Claude Haiku 5.5" }] }], full: (id: string) => id && !id.includes("/") ? "github-copilot/" + id : id,async checkVoice(){}},
  brainFactory:()=>({async ask(request){if(request.source!=="event")console.log("BACKEND",JSON.stringify({meeting:request.meeting,text:request.text,turns:request.turns.map(turn=>turn.text)}));return{status:"answered",answer:/how many/i.test(request.text)?"Two of your jobs are running.":"The fixture backend received the request."};},async cancel(){},health:()=>({state:"ready",model:"fixture",thinking:"low",login:"verified"}),async shutdown(){}})});
 app.server.listen(4383,"127.0.0.1");await once(app.server,"listening");
 const make=(title:string,prompt:string)=>app.jobs.create({title,cwd:dir,prompt},title);
 const done=await make("Export the weekly report","Create the weekly report as a PDF.");app.jobs.claim();app.jobs.finish(done.id,"Saved report.pdf and checked that it opens.");
 const ask=await make("Migrate the billing database","Move billing to the new schema.");app.jobs.claim();app.jobs.question(ask.id,"The staging copy is two days old. Refresh it first, or continue with it?");
 await make("Tidy the photo archive","Remove exact duplicates from the archive.");app.jobs.claim();
 app.store.turn("s","user","1","Can you get the billing migration going?",true);app.store.turn("s","assistant","1","It's started. The worker has a question about the staging copy, which I've put on your board.",true);
 app.whiteboard.turn(true);app.whiteboard.put({title:"How Thea fits together",boxes:[{id:"mac",label:"Mac app",icon:"laptop"},{id:"phone",label:"iPhone app",icon:"smartphone"},{id:"wa",label:"WhatsApp",icon:"logo:whatsapp-icon"},{id:"server",label:"Thea's server",color:"violet"},{id:"voice",label:"Live voice",icon:"audio-lines",color:"blue"},{id:"brain",label:"Brain",icon:"brain",color:"green"},{id:"workers",label:"Workers",icon:"hammer",color:"orange"}],arrows:[{from:"mac",to:"server"},{from:"phone",to:"server"},{from:"wa",to:"server"},{from:"server",to:"voice",both:true},{from:"server",to:"brain"},{from:"brain",to:"workers",label:"longer jobs"}]});app.identity.setTimezone("Asia/Dubai");app.schedules.add({text:"Call my sister",inMinutes:95});app.schedules.add({text:"Tell me how my jobs are going",cron:"0 8 * * 1-5",task:true});app.identity.setName("Priya");app.identity.remember("Is vegetarian","owner");app.identity.remember("Prefers short answers without waffle","preference");app.identity.remember("Daughter Asha starts school in September","person");
 // --elsewhere=iphone shows a call on another device without making one.
 const elsewhere=process.argv.find(value=>value.startsWith("--elsewhere="))?.slice(12);if(elsewhere)app.voice.status={state:"listening",session:"elsewhere",device:elsewhere as "mac"|"iphone"|"ipad"};
 console.log("Mac client fixture API on 4383");
 await new Promise<void>(yes=>{process.once("SIGTERM",yes);process.once("SIGINT",yes);});
 for(const row of app.store.db.prepare("SELECT status,request FROM delegations ORDER BY rowid").all())console.log("DELEGATION",JSON.stringify(row));
 for(const turn of app.store.turns(40))console.log("TURN",turn.speaker,JSON.stringify(turn.text));
 await app.close();await rm(dir,{recursive:true,force:true});
});
