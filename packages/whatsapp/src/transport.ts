import "./libsignal-logging.js";
import makeWASocket,{Browsers,DisconnectReason,generateMessageIDV2,fetchLatestBaileysVersion,getContentType,normalizeMessageContent,toNumber,useMultiFileAuthState,type WAMessage,type WASocket} from "baileys";
import {pino} from "pino";
import {mkdir,open,readdir,chmod,lstat,unlink,rm} from "node:fs/promises";
import {join} from "node:path";
import {directJid,identifyDirect} from "./owner-identity.js";
import type {TextTransport,TextMessage} from "./index.js";

export async function incomingText(message:WAMessage,type:string,options:{me:{id?:string;lid?:string}|undefined;pnForLid:(lid:string)=>Promise<string|null>;allow:Set<string>;startedAt:number;isEcho:(id:string)=>boolean;now?:number}):Promise<TextMessage|undefined>{
 if(!message.key.id||!message.message||options.isEcho(message.key.id))return;
 const identity=await identifyDirect(message.key,directJid(options.me?.id)||"",options.me,options.pnForLid);
 if(!identity||!identity.owner&&!options.allow.has(identity.sender))return;
 if(type!=="notify"&&!(type==="append"&&identity.owner&&message.key.fromMe))return;
 const timestamp=toNumber(message.messageTimestamp??0)*1000;
 if(!timestamp||timestamp<options.startedAt||timestamp>(options.now??Date.now())+60000)return;
 const content=normalizeMessageContent(message.message),kind=getContentType(content);
 const text=kind==="conversation"?content?.conversation:kind==="extendedTextMessage"?content?.extendedTextMessage?.text:undefined;
 if(typeof text!=="string"||!text.trim()||text.length>4000)return;
 if(identity.owner&&message.key.fromMe&&(text.startsWith("Thea: ")||text.startsWith("π *Pi*")))return;
 return{id:message.key.id,jid:identity.chat,text,timestamp};
}


const logger=pino({level:"silent"});
export function baileysTransport(options:{dir:string}):TextTransport{
 let socket:WASocket|undefined,events:Parameters<TextTransport["open"]>[0],stopped=true,online=false,retries=0;
 let reconnect:ReturnType<typeof setTimeout>|undefined,locked=false,startedAt=0,saving=Promise.resolve();
 let version:[number,number,number]|undefined;
 const authDir=join(options.dir,"auth"),lockPath=join(options.dir,"lock");
 const secure=async()=>{for(const file of await readdir(authDir)){const path=join(authDir,file);try{if((await lstat(path)).isSymbolicLink())throw Error("Unsafe auth file");await chmod(path,0o600);}catch(error){if((error as NodeJS.ErrnoException).code!=="ENOENT")throw error;}}};
 const schedule=(delay=Math.min(60000,1000*2**Math.min(retries++,6)))=>{
  if(stopped||reconnect)return;reconnect=setTimeout(()=>{reconnect=undefined;void connect().catch(()=>{events.status("disconnected","WhatsApp connection failed; retrying.");schedule();});},delay);reconnect.unref();
 };
 const receive=async(sock:WASocket,message:WAMessage,type:string)=>{
  const parsed=await incomingText(message,type,{me:sock.user,pnForLid:lid=>sock.signalRepository.lidMapping.getPNForLID(lid),allow:events.allowed(),startedAt,isEcho:events.isEcho});
  if(parsed&&!stopped&&sock===socket)events.message(parsed);
 };
 const connect=async()=>{
  if(stopped)return;events.status("connecting");
  const {state,saveCreds}=await useMultiFileAuthState(authDir);await secure();
  const setKeys=state.keys.set.bind(state.keys);state.keys.set=async(data)=>{await setKeys(data);await secure();};
  version??=(await fetchLatestBaileysVersion({signal:AbortSignal.timeout(5000)}).catch(()=>undefined))?.version;
  const sock=makeWASocket({auth:state,version,logger,browser:Browsers.ubuntu("Thea"),markOnlineOnConnect:false,syncFullHistory:false,getMessage:async()=>undefined});socket=sock;
  saving=Promise.resolve();
  sock.ev.on("creds.update",()=>{if(sock!==socket)return;saving=saving.then(async()=>{await saveCreds();await secure();}).catch(()=>{events.status("error","Could not save WhatsApp login.");sock.end(new Error("Credential storage failed"));});});
  sock.ev.on("connection.update",({connection,lastDisconnect,qr})=>{
   if(stopped||sock!==socket)return;
   if(qr)events.qr(qr);
   if(connection==="open"){online=true;retries=0;events.status("connected");}
   if(connection==="close"){
    online=false;
    const code=(lastDisconnect?.error as {output?:{statusCode?:number}}|undefined)?.output?.statusCode;
    if(code===DisconnectReason.loggedOut||code===DisconnectReason.connectionReplaced){stopped=true;events.status("error",code===DisconnectReason.loggedOut?"Thea was removed from Linked devices on the phone. Choose Pair again.":"Another client took over this login. Thea will not fight it.");return;}
    events.status("disconnected","WhatsApp disconnected; reconnecting.");schedule(code===DisconnectReason.restartRequired?500:undefined);
   }
  });
  sock.ev.on("messages.upsert",({messages,type})=>{for(const message of messages)void receive(sock,message,type).catch(()=>events.status("error","A WhatsApp message could not be processed."));});
 };
 const close=async()=>{stopped=true;online=false;clearTimeout(reconnect);reconnect=undefined;socket?.end(new Error("Thea is stopping"));socket=undefined;if(locked){await unlink(lockPath);locked=false;}};
 return{
  async open(callbacks){
   events=callbacks;await mkdir(options.dir,{recursive:true,mode:0o700});if((await lstat(options.dir)).isSymbolicLink())throw Error("Unsafe WhatsApp state directory");await chmod(options.dir,0o700);
   const lock=await open(lockPath,"wx",0o600);locked=true;await lock.writeFile(String(process.pid));await lock.close();
   await mkdir(authDir,{recursive:true,mode:0o700});if((await lstat(authDir)).isSymbolicLink())throw Error("Unsafe auth directory");await chmod(authDir,0o700);
   stopped=false;startedAt=Math.ceil(Date.now()/1000)*1000;
   try{await connect();}catch{events.status("disconnected","WhatsApp connection failed; retrying.");schedule();}
  },
  connected:()=>online&&!stopped,
  messageId:()=>generateMessageIDV2(socket?.user?.id),
  async send(jid,text,id){
   if(!socket||!online||stopped)throw Error("WhatsApp offline");const sock=socket;
   let timer:ReturnType<typeof setTimeout>|undefined;
   try{await Promise.race([sock.sendMessage(jid,{text},{messageId:id}),new Promise<never>((_,no)=>{timer=setTimeout(()=>{sock.end(new Error("Send outcome uncertain"));no(Error("Send outcome uncertain"));},60000);})]);}
   finally{clearTimeout(timer);}
  },
  account:()=>directJid(socket?.user?.id)?.split("@")[0],
  async unlink(){
   const sock=socket,live=online;stopped=true;let told=false,timer:ReturnType<typeof setTimeout>|undefined;
   if(sock&&live)try{await Promise.race([sock.logout(),new Promise<never>((_,no)=>{timer=setTimeout(()=>no(Error("Logout timed out")),10000);})]);told=true;}catch{/* The local login is deleted regardless. */}finally{clearTimeout(timer);}
   await close();await saving.catch(()=>{});await rm(authDir,{recursive:true,force:true,maxRetries:3});return told;
  },
  close,
 };
}
