import { createHmac, timingSafeEqual } from "node:crypto";
import { jobColumn, type Job, type BoardColumn } from "@thea/shared";
export {initializeBoard,moveBoard,startVikunja} from "./setup.js";
export {webhookProxy} from "./proxy.js";
export interface BoardTask {id:number;title:string;description:string;project_id:number;done:boolean;buckets?:{id:number;project_view_id:number}[];labels?:{id:number;title:string}[]}
export interface Board {list():Promise<BoardTask[]>;create(job:Job):Promise<number>;sync(job:Job):Promise<void>;column(task:BoardTask):BoardColumn|undefined}
export interface BoardConfig {baseUrl:string;token:string;project:number;view:number;buckets:Record<BoardColumn,number>;secret:string;proxyPort?:number}
export function signature(body:Buffer,header:string|undefined,secret:string){
 if(!secret||!header||!/^[a-f0-9]{64}$/i.test(header))return false;
 return timingSafeEqual(createHmac("sha256",secret).update(body).digest(),Buffer.from(header,"hex"));
}
export const marker=(id:string)=>"<!-- thea-job:"+id+" -->";
export function taskJobId(task:BoardTask){return task.description.match(/<!-- thea-job:([a-f0-9-]{36}) -->/)?.[1];}
export function taskPrompt(task:BoardTask){return task.description.replace(/<!-- thea-job:[a-f0-9-]+ -->\s*/,"").trim();}
export class Vikunja implements Board {
 private layout?:Promise<void>;
 private ensureLayout(){
  if(!this.layout)this.layout=(async()=>{const path="/projects/"+this.config.project+"/views/"+this.config.view;const view=await this.api<Record<string,unknown>>(path);if(view.done_bucket_id!==this.config.buckets.done||view.default_bucket_id!==this.config.buckets.ready)await this.api(path,"POST",{...view,default_bucket_id:this.config.buckets.ready,done_bucket_id:this.config.buckets.done});})().catch(error=>{this.layout=undefined;throw error;});
  return this.layout;
 }
 constructor(readonly config:BoardConfig,private request=fetch){
  const u=new URL(config.baseUrl);
  if(u.username||u.password||u.search||u.hash||!(u.protocol==="https:"||u.protocol==="http:"&&["127.0.0.1","localhost","[::1]"].includes(u.hostname)))throw new Error("Vikunja requires HTTPS or loopback HTTP.");
  if(!config.token||!config.secret||![config.project,config.view,...Object.values(config.buckets)].every(v=>Number.isSafeInteger(v)&&v>0))throw new Error("Invalid Vikunja configuration.");
 }
 async api<T>(path:string,method="GET",body?:object):Promise<T>{
  const response=await this.request(this.config.baseUrl.replace(/\/$/,"")+path,{method,headers:{Authorization:"Bearer "+this.config.token,"Content-Type":"application/json"},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(8000)});
  if(!response.ok)throw new Error("Vikunja request failed (HTTP "+response.status+").");
  return await response.json() as T;
 }
 async list(){
  await this.ensureLayout();
  const tasks:BoardTask[]=[];
  for(let page=1;page<=1000;page++){
   const query=new URLSearchParams({filter:"project_id = "+this.config.project,expand:"buckets",page:String(page),per_page:"100"});
   const batch=await this.api<BoardTask[]>("/tasks?"+query);
   if(!Array.isArray(batch))throw new Error("Unexpected Vikunja task response.");
   tasks.push(...batch.filter(t=>t.project_id===this.config.project));
   if(batch.length<100)return tasks;
  }
  throw new Error("Vikunja task pagination exceeded its bound.");
 }
 column(task:BoardTask){const bucket=task.buckets?.find(b=>b.project_view_id===this.config.view);return (Object.entries(this.config.buckets) as [BoardColumn,number][]).find(([,id])=>id===bucket?.id)?.[0];}
 async create(job:Job){
  const task=await this.api<BoardTask>("/projects/"+this.config.project+"/tasks","PUT",{title:job.title,description:marker(job.id)+"\n"+job.prompt});
  if(!Number.isSafeInteger(task.id)||task.id<=0)throw new Error("Vikunja returned no task ID.");
  return task.id;
 }
 async sync(job:Job){
  await this.ensureLayout();
  if(!job.taskId)throw new Error("No board task is bound.");
  const task=await this.api<BoardTask>("/tasks/"+job.taskId);
  if(task.project_id!==this.config.project)throw new Error("Task belongs to another project.");
  const done=job.state==="done"||job.state==="cancelled";
  if(task.done!==done)await this.api("/tasks/"+job.taskId,"POST",{...task,done});
  const bucket=this.config.buckets[jobColumn(job.state)];
  await this.api("/projects/"+this.config.project+"/views/"+this.config.view+"/buckets/"+bucket+"/tasks","POST",{task_id:job.taskId,bucket_id:bucket,project_view_id:this.config.view});
  if(job.state==="cancelled"&&!task.labels?.some(l=>l.title==="cancelled")){
   let label=(await this.api<{id:number;title:string}[]>("/labels?s=cancelled")).find(l=>l.title==="cancelled");
   if(!label)label=await this.api("/labels","PUT",{title:"cancelled"});
   await this.api("/tasks/"+job.taskId+"/labels","PUT",{label_id:label!.id});
  }
 }
}
