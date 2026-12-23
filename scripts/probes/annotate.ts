// What the real brain designs when asked for annotations. Writes each to .local/probes for TheaProbe walls.
import {mkdtemp,rm,writeFile} from "node:fs/promises";import {tmpdir} from "node:os";import {join,resolve} from "node:path";
import {Identity,Store} from "@thea/db";import {Approvals} from "@thea/policy";import {Brain,sdkDriver} from "@thea/brain";
import {Annotations,Icons} from "../../apps/server/src/annotations.js";import {main,required} from "./common.js";
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run makes several Copilot requests.");
 const dir=await mkdtemp(join(tmpdir(),"thea-annotate-")),store=new Store(":memory:"),identity=new Identity(store),annotations=new Annotations(store,new Icons(resolve(".local/icons"))),model=required("THEA_BRAIN_MODEL"),thinking=process.env.THEA_BRAIN_THINKING||"low";identity.setName("Sam");annotations.turn(true);
 const brain:Brain=new Brain(model,thinking,()=>sdkDriver({cwd:dir,sessionDir:join(dir,"brain"),model,thinking,approvals:new Approvals(store),mcp:false,identity,annotations:{view:()=>annotations.view(),show:input=>annotations.show(input),sketch:input=>annotations.sketch(input),describe:()=>annotations.describe(),clear:()=>annotations.clear(),icons:query=>annotations.icons.find(query),allowed:()=>brain.conversing(),meeting:()=>true}}),()=>{},90_000);identity.mayLearn=()=>brain.conversing();
 try{for(const [i,text] of (process.argv.includes("--sketch")?["Draw an example Azure architecture for a web shop, with the Azure icons.","Add a CDN in front, and make the database green.","Sketch how we decide whether to refund a customer.","Draw a simple house with a tree and a sun.","Take that down."]:["Show a sketch of an example Azure architecture for a web shop, with the Azure icons.","Now show the agenda: budget, hiring, and launch date.","Tick off budget and hiring.","Show that our costs went from 40 thousand in October to 52 in November and 31 in December, as a chart.","Take that down."]).entries()){
  const from=Date.now(),answer=await brain.ask({id:"p"+i,text,mode:"ask",turns:[],progress(){},...(i<4?{meeting:true}:{})}),showing=annotations.view().showing;
  console.log(JSON.stringify({asked:text,ms:Date.now()-from,said:answer.answer,showing:showing?{width:showing.width,icons:(showing.html.match(/class="icon/g)||[]).length,bytes:showing.html.length}:null}));if(showing)await writeFile(resolve(`.local/probes/annotation-${i}.html`),showing.html);
 }}finally{await brain.shutdown();store.close();await rm(dir,{recursive:true,force:true});}
});
