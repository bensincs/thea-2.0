import type { Store } from "@thea/db";
import { redact } from "@thea/policy";
import { requestMode,type BrainPort,type Update } from "@thea/shared";
import { toDataURL } from "qrcode";
export { baileysTransport } from "./transport.js";
export interface WhatsAppHealth {enabled:boolean;state:"off"|"connecting"|"pairing"|"connected"|"disconnected"|"error";message?:string;pending?:number;uncertain?:number;busy?:number}
export interface WhatsAppSettings {enabled:boolean;allow:string[]}
/** Accepts how people write numbers, and stores digits with a country code. */
export function phone(value:unknown):string{
 const digits=typeof value==="string"&&value.length<40&&/^\s*\+?[\d\s().-]+$/.test(value)?value.replace(/\D/g,"").replace(/^00/,""):"";
 if(!/^[1-9]\d{6,14}$/.test(digits))throw new WhatsAppError("Enter the full number with its country code, for example +44 7700 900123.");
 return digits;
}
export class WhatsAppError extends Error {status=400;}
export interface TextMessage {id:string;jid:string;text:string;timestamp:number}
export interface TextTransport {
 open(events:{message:(message:TextMessage)=>void;status:(state:WhatsAppHealth["state"],message?:string)=>void;qr:(value:string)=>void;isEcho:(id:string)=>boolean;allowed:()=>Set<string>}):Promise<void>;
 /** Digits of the linked account, once known. */
 account?():string|undefined;
 /** Signs out and deletes this login. False when WhatsApp could not be told. */
 unlink?():Promise<boolean>;
 connected():boolean;
 messageId():string;
 send(jid:string,text:string,id:string):Promise<void>;
 close():Promise<void>;
}
interface Inbox {id:string;jid:string;text:string;state:string}
interface Outbox {id:string;jid:string;text:string;message_id:string|null}
export class WhatsAppService {
 private state:Omit<WhatsAppHealth,"enabled">={state:"off"};private settings:WhatsAppSettings;private revoked=new Set<string>();private changing:Promise<unknown>=Promise.resolve();
 private qr?:{value:string;expires:number};
 private timer?:ReturnType<typeof setInterval>;private processing?:Promise<void>;private sending?:Promise<void>;private closed=false;
 private active=new Set<string>();private urgent=new Set<Promise<void>>();
 constructor(private store:Store,private brain:BrainPort,private transport:TextTransport,private publish:(update:Update)=>void=()=>{},private log:(event:string)=>void=()=>{},first:WhatsAppSettings={enabled:true,allow:[]}){
  const saved=store.db.prepare("SELECT value FROM settings WHERE key='whatsapp'").get();
  this.settings=saved?JSON.parse(String(saved.value)):first;if(!saved)this.save();
  // Side effects may already have occurred. Never replay a model request after a crash.
  store.db.exec("UPDATE whatsapp_inbox SET state='uncertain' WHERE state='processing'; UPDATE whatsapp_outbox SET state='uncertain' WHERE state='sending';");
 }
 private save(){this.store.db.prepare("INSERT INTO settings(key,value) VALUES('whatsapp',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(this.settings));}
 /** Phone numbers are for the owner's own app, never for public health. */
 async status(pair=false){const account=this.transport.account?.();return{...(pair?await this.pairing():this.health()),allow:this.settings.allow,...(account?{account}:{})};}
 private serial<T>(work:()=>Promise<T>):Promise<T>{const next=this.changing.then(work,work);this.changing=next.catch(()=>{});return next;}
 configure(change:{enabled?:unknown;add?:unknown;remove?:unknown}){return this.serial(async()=>{
  if(this.closed)throw new WhatsAppError("Thea is stopping.");
  if(change.enabled!==undefined&&typeof change.enabled!=="boolean")throw new WhatsAppError("Expected enabled to be true or false.");
  const add=change.add===undefined?undefined:phone(change.add),remove=change.remove===undefined?undefined:phone(change.remove),before=this.settings;
  const allow=before.allow.filter(number=>number!==remove);if(add&&!allow.includes(add))allow.push(add);
  if(allow.length>50)throw new WhatsAppError("Thea can have at most 50 allowed numbers.");
  this.settings={enabled:change.enabled===undefined?before.enabled:change.enabled as boolean,allow};
  this.store.transaction(()=>{this.save();this.store.decision("owner","whatsapp","whatsapp_settings",{enabled:this.settings.enabled,...(add?{added:add}:{}),...(remove?{removed:remove}:{})});});
  if(add)this.revoked.delete(add+"@s.whatsapp.net");
  if(remove&&before.allow.includes(remove)&&remove!==add){const jid=remove+"@s.whatsapp.net";this.revoked.add(jid);await this.drop(jid);}
  if(before.enabled&&!this.settings.enabled){await this.transport.close();this.qr=undefined;this.state={state:"off"};await this.drop();}
  else if(!before.enabled&&this.settings.enabled)await this.connect();
 });}
 /** Forgets this WhatsApp login, then offers a fresh pairing code. */
 unlink(){return this.serial(async()=>{
  if(this.closed)throw new WhatsAppError("Thea is stopping.");
  this.qr=undefined;const told=await this.transport.unlink?.()??false;this.state={state:"off"};await this.drop();this.store.decision("owner","whatsapp","whatsapp_unlinked",{});
  if(this.settings.enabled)await this.connect();
  return told;
 });}
 /** Nothing queued for a removed person, or for a switched-off channel, may run or be sent later. */
 private async drop(jid?:string){
  for(const table of ["whatsapp_inbox","whatsapp_outbox"])this.store.db.prepare("UPDATE "+table+" SET state='cancelled' WHERE state='pending' AND (? IS NULL OR jid=?)").run(jid??null,jid??null);
  await this.brain.cancel([...this.active].filter(id=>!jid||id.startsWith("whatsapp:"+jid+":")));
 }
 health():WhatsAppHealth{return{enabled:this.settings.enabled,...this.state,busy:Number(this.store.db.prepare("SELECT (SELECT count(*) FROM whatsapp_inbox WHERE state=\u0027processing\u0027)+(SELECT count(*) FROM whatsapp_outbox WHERE state IN (\u0027pending\u0027,\u0027sending\u0027)) AS n").get()!.n),pending:Number(this.store.db.prepare("SELECT count(*) AS n FROM whatsapp_inbox WHERE state='pending'").get()!.n),uncertain:Number(this.store.db.prepare("SELECT count(*) AS n FROM whatsapp_inbox WHERE state='uncertain'").get()!.n)+Number(this.store.db.prepare("SELECT count(*) AS n FROM whatsapp_outbox WHERE state='uncertain'").get()!.n)};}
 async pairing(){return{...this.health(),...(this.qr&&this.qr.expires>Date.now()?{qr:await toDataURL(this.qr.value,{width:280,margin:2})}:{})};}
 async start(){
  this.timer=setInterval(()=>{void this.tick();},500);this.timer.unref();
  await this.serial(async()=>{if(this.settings.enabled&&!this.closed)await this.connect();});
 }
 private async connect(){
  this.state={state:"connecting"};
  try{await this.transport.open({allowed:()=>new Set(this.settings.allow.map(number=>number+"@s.whatsapp.net")),message:message=>this.accept(message),isEcho:id=>!!this.store.db.prepare("SELECT id FROM whatsapp_outbox WHERE message_id=?").get(id),status:(state,message)=>{this.state={state,...(message?{message}:{})};if(state!=="pairing")this.qr=undefined;this.log("whatsapp_"+state);},qr:value=>{this.qr={value,expires:Date.now()+60000};this.state={state:"pairing"};this.log("whatsapp_pairing_required");}});}
  catch{await this.transport.close().catch(()=>{});this.state={state:"error",message:"WhatsApp could not start. Check its private state directory and connection."};this.log("whatsapp_start_failed");}
 }
 accept(message:TextMessage){
  if(this.closed||!this.settings.enabled||this.revoked.has(message.jid)||!message.id||message.id.length>200||!/^[1-9]\d{0,19}@(s\.whatsapp\.net|lid)$/.test(message.jid)||!message.text.trim()||message.text.length>4000)return;
  if(this.store.db.prepare("SELECT id FROM whatsapp_outbox WHERE message_id=?").get(message.id))return;
  const id=message.jid+":"+message.id;
  if(Number(this.store.db.prepare("SELECT count(*) AS n FROM whatsapp_inbox WHERE state='pending'").get()!.n)>=100){this.log("whatsapp_inbox_full");return;}
  const inserted=this.store.db.prepare("INSERT OR IGNORE INTO whatsapp_inbox(id,jid,text,received,state) VALUES(?,?,?,?,'pending')").run(id,message.jid,redact(message.text.trim()),Date.now()).changes;
  if(!inserted)return;
  this.log("whatsapp_message_received");
  // Explicit stop must not sit behind the very request it is meant to stop.
  if(this.mode(message.text)!=="ask"){const task=this.process({id,jid:message.jid,text:redact(message.text.trim()),state:"pending"});this.urgent.add(task);void task.finally(()=>this.urgent.delete(task));}
  else void this.tick();
 }
 private mode(text:string){return requestMode(text.trim()==="/stop"?"stop":text);}
 /** Where to reach the owner: the first allowed number, or the linked account's own chat. */
 owner():string|undefined{const number=this.settings.allow[0]||this.transport.account?.();return number?number+"@s.whatsapp.net":undefined;}
 /** Starts a message instead of answering one. It waits in the outbox if WhatsApp is briefly offline. */
 notify(id:string,text:string,jid=this.owner()):boolean{
  if(this.closed||!this.settings.enabled||!jid||this.revoked.has(jid)||["off","error","pairing"].includes(this.state.state))return false;
  if(jid!==this.owner()&&!this.settings.allow.includes(jid.split("@")[0]!))return false;
  this.enqueue("reminder:"+id,jid,text);void this.tick();return true;
 }
 private enqueue(id:string,jid:string,text:string){
  if(!this.settings.enabled||this.revoked.has(jid))return;
  const parts:string[]=[];let part="";for(const character of redact(text)){if(part.length+character.length>3500){parts.push(part);part="";}part+=character;}if(part)parts.push(part);
  for(const [index,text]of parts.entries())this.store.db.prepare("INSERT OR IGNORE INTO whatsapp_outbox(id,reply_to,jid,text,state,created) VALUES(?,?,?,?,'pending',?)").run(id+":"+index,id,jid,text,Date.now());
 }
 private async process(row:Inbox){
  if(this.closed||!this.store.db.prepare("UPDATE whatsapp_inbox SET state='processing' WHERE id=? AND state='pending'").run(row.id).changes)return;
  const session="whatsapp:"+row.jid,requestId="whatsapp:"+row.id;this.active.add(requestId);
  try{
   const turn=this.store.turn(session,"user",row.id,row.text,true);this.publish({type:"turn",data:turn});
   const result=await this.brain.ask({id:requestId,channel:session,turns:this.store.turns().filter(t=>t.session===session).slice(-10),text:row.text,mode:this.mode(row.text),progress:()=>{}});
   const answer=result.answer||(result.status==="superseded"?"That request was superseded or cancelled.":"Stopped before a result was confirmed.");
   this.store.transaction(()=>{this.store.db.prepare("UPDATE whatsapp_inbox SET state='done',answer=? WHERE id=?").run(answer,row.id);this.enqueue(row.id,row.jid,answer);});
   this.publish({type:"turn",data:this.store.turn(session,"assistant",row.id,answer,true)});
  }catch{
   this.store.transaction(()=>{this.store.db.prepare("UPDATE whatsapp_inbox SET state='uncertain' WHERE id=?").run(row.id);this.enqueue(row.id,row.jid,"I could not confirm the result. Check the current state before asking me to repeat an action.");});
   this.log("whatsapp_request_uncertain");
  }finally{this.active.delete(requestId);}
 }
 tick():Promise<void>{
  if(this.closed)return Promise.resolve();
  if(!this.processing){const row=this.store.db.prepare("SELECT * FROM whatsapp_inbox WHERE state='pending' ORDER BY received,rowid LIMIT 1").get() as unknown as Inbox|undefined;
   if(row)this.processing=this.process(row).finally(()=>{this.processing=undefined;});}
  if(!this.sending&&this.transport.connected())this.sending=this.flush().finally(()=>{this.sending=undefined;});
  return Promise.all([this.processing,this.sending]).then(()=>{});
 }
 private async flush(){
  while(!this.closed&&this.transport.connected()){
   const row=this.store.db.prepare("SELECT * FROM whatsapp_outbox o WHERE state='pending' AND NOT EXISTS(SELECT 1 FROM whatsapp_outbox earlier WHERE earlier.reply_to=o.reply_to AND earlier.state='uncertain') ORDER BY created,rowid LIMIT 1").get() as unknown as Outbox|undefined;if(!row)return;
   const messageId=this.transport.messageId();
   // Persist before the network call so echoes and restart ambiguity are recognizable.
   this.store.db.prepare("UPDATE whatsapp_outbox SET state='sending',message_id=? WHERE id=? AND state='pending'").run(messageId,row.id);
   try{await this.transport.send(row.jid,row.text,messageId);this.store.db.prepare("UPDATE whatsapp_outbox SET state='sent' WHERE id=?").run(row.id);this.log("whatsapp_reply_sent");}
   catch{this.store.db.prepare("UPDATE whatsapp_outbox SET state='uncertain' WHERE id=?").run(row.id);this.log("whatsapp_send_uncertain");return;}
  }
 }
 async close(){this.closed=true;clearInterval(this.timer);await this.changing;await this.transport.close();await this.brain.cancel([...this.active]);await Promise.allSettled([this.processing,this.sending,...this.urgent]);}
}
