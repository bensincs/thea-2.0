import {spawn,execFile} from "node:child_process";
import {promisify} from "node:util";
import {once} from "node:events";
import {mkdir,writeFile,readFile} from "node:fs/promises";
import {existsSync} from "node:fs";
import {resolve,join} from "node:path";
import {randomBytes} from "node:crypto";
import {setTimeout as sleep} from "node:timers/promises";
import type {BoardConfig} from "./index.js";
const exec=promisify(execFile);
export async function startVikunja(binary:string,dir:string,port:number){
 const child=spawn(resolve(binary),["--config",join(resolve(dir),"config.yml"),"web"],{cwd:resolve(dir),stdio:"ignore"});
 let ended=false;child.once("exit",()=>{ended=true;});const exit=once(child,"exit");
 const stop=async()=>{if(!ended)child.kill("SIGTERM");const timer=setTimeout(()=>child.kill("SIGKILL"),3000);try{await exit;}finally{clearTimeout(timer);}};
 try{
  for(let i=0;i<80;i++){
   if(ended)throw new Error("Vikunja exited during startup.");
   try{const response=await fetch("http://127.0.0.1:"+port+"/api/v1/info",{signal:AbortSignal.timeout(500)});if(response.ok)return{child,stop};}catch{}
   await sleep(250);
  }
  throw new Error("Vikunja did not become ready.");
 }catch(error){await stop();throw error;}
}
export async function initializeBoard(options:{binary:string;dir:string;port:number;proxyPort:number;hookTarget:string}):Promise<BoardConfig>{
 const dir=resolve(options.dir);const file=join(dir,"thea.json");
 if(existsSync(file))return JSON.parse(await readFile(file,"utf8")) as BoardConfig;
 if(existsSync(join(dir,"vikunja.db")))throw new Error("Existing Vikunja data has no Thea config. Refusing to overwrite or rebootstrap it.");
 await mkdir(dir,{recursive:true,mode:0o700});
 await writeFile(join(dir,"config.yml"),JSON.stringify({
  service:{interface:"127.0.0.1:"+options.port,publicurl:"http://127.0.0.1:"+options.port+"/",rootpath:dir,secret:randomBytes(32).toString("hex"),enableregistration:false},
  database:{type:"sqlite",path:join(dir,"vikunja.db")},files:{basepath:join(dir,"files")},
  cors:{enable:false},sentry:{enabled:false,frontendenabled:false},
  // Default SSRF protection stays on. A local proxy permits only the signed callback.
  outgoingrequests:{proxyurl:"http://127.0.0.1:"+options.proxyPort},
 }),{mode:0o600});
 const args=["--config",join(dir,"config.yml")];
 const password=randomBytes(32).toString("hex");
 try{
  await exec(resolve(options.binary),[...args,"migrate"],{cwd:dir,timeout:30000});
  await exec(resolve(options.binary),[...args,"user","create","--username","thea","--email","thea@example.invalid","--password",password],{cwd:dir,timeout:15000});
 }catch{throw new Error("Vikunja initialization failed. Credentials were not logged; inspect the local config before retrying.");}
 const running=await startVikunja(options.binary,dir,options.port);
 let token="";
 const baseUrl="http://127.0.0.1:"+options.port+"/api/v1";
 async function api<T>(path:string,method="GET",body?:object):Promise<T>{
  const response=await fetch(baseUrl+path,{method,headers:{"Content-Type":"application/json",Authorization:"Bearer "+token},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(8000)});
  if(!response.ok)throw new Error("Vikunja setup API failed (HTTP "+response.status+").");
  return await response.json() as T;
 }
 try{
  token=(await api<{token:string}>("/login","POST",{username:"thea",password})).token;
  const project=(await api<{id:number}>("/projects","PUT",{title:"Thea"})).id;
  const view=(await api<{id:number}>("/projects/"+project+"/views","PUT",{title:"Thea board",view_kind:"kanban",bucket_configuration_mode:"manual"})).id;
  const existing=await api<{id:number;title:string}[]>("/projects/"+project+"/views/"+view+"/buckets");
  const buckets={} as BoardConfig["buckets"];
  for(const [i,[key,title]] of Object.entries({ready:"Ready",running:"Running",needs_you:"Needs you",done:"Done"}).entries()){
   const old=existing[i];
   const bucket=old?await api<{id:number}>("/projects/"+project+"/views/"+view+"/buckets/"+old.id,"POST",{...old,title}):await api<{id:number}>("/projects/"+project+"/views/"+view+"/buckets","PUT",{title});
   buckets[key as keyof typeof buckets]=bucket.id;
  }
  const viewPath="/projects/"+project+"/views/"+view;
  const layout=await api<Record<string,unknown>>(viewPath);
  await api(viewPath,"POST",{...layout,default_bucket_id:buckets.ready,done_bucket_id:buckets.done});
  const secret=randomBytes(32).toString("hex");
  await api("/projects/"+project+"/webhooks","PUT",{target_url:options.hookTarget,secret,events:["task.created","task.updated"],is_enabled:true});
  const routes=await api<Record<string,Record<string,unknown>>>("/routes");const permissions:Record<string,string[]>={};
  for(const group of ["projects","projects_views","projects_views_tasks","projects_webhooks","tasks","labels","tasks_labels"])if(routes[group])permissions[group]=Object.keys(routes[group]!);
  const limited=await api<{token:string}>("/tokens","PUT",{title:"Thea board service",expires_at:new Date(Date.now()+3650*86400000).toISOString(),permissions});
  const config:BoardConfig={baseUrl,token:limited.token,project,view,buckets,secret,proxyPort:options.proxyPort};
  await writeFile(file,JSON.stringify(config,null,2)+"\n",{mode:0o600});return config;
 }finally{await running.stop();}
}
/** The board's settings hold full paths, so they are corrected when its folder came from another machine. */
export async function moveBoard(dir:string){
 const file=join(resolve(dir),"config.yml");if(!existsSync(file))return;
 const config=JSON.parse(await readFile(file,"utf8"));config.service.rootpath=resolve(dir);config.database.path=join(resolve(dir),"vikunja.db");config.files.basepath=join(resolve(dir),"files");
 await writeFile(file,JSON.stringify(config),{mode:0o600});
}
