import {randomUUID} from "node:crypto";
import type {Store} from "@thea/db";
export interface Announcement {id:number;kind:"done"|"failed"|"question";text:string;created:number}
export function clip(text:string,bytes:number){let result="";for(const point of text){if(Buffer.byteLength(result+point)>bytes)break;result+=point;}return result;}
export class Announcements {
 constructor(private store:Store,private coalesceMs=1500){}
 pending(){return this.store.db.prepare("SELECT id,kind,text,created FROM announcements WHERE state='pending' ORDER BY priority DESC,created,id LIMIT 50").all() as unknown as Announcement[];}
 health(){return{pending:Number(this.store.db.prepare("SELECT count(*) AS n FROM announcements WHERE state='pending'").get()!.n),uncertain:Number(this.store.db.prepare("SELECT count(*) AS n FROM announcements WHERE state='uncertain'").get()!.n)};}
 prepare(session:string,connectedAt:number){
  const rows=this.pending();if(!rows.length)return;
  const oldest=Math.min(...rows.map(row=>row.created)),newest=Math.max(...rows.map(row=>row.created));
  if(Date.now()-newest<this.coalesceMs&&Date.now()-oldest<5000)return;
  const away=rows.some(row=>row.created<connectedAt);
  let text=(away?"Updates while you were away. ":"Job updates. ")+rows.map(row=>row.text).join(" ");
  if(rows.length>3||Buffer.byteLength(text)>460){
    const labels={done:"finished",failed:"failed",question:"need attention"} as const;
    const counts=(Object.keys(labels) as (keyof typeof labels)[]).flatMap(kind=>{const n=rows.filter(row=>row.kind===kind).length;return n?[n+" job"+(n===1?"":"s")+" "+labels[kind]]:[];});
    text=(away?"Updates while you were away: ":"Job updates: ")+counts.join("; ")+". Details are on the board.";
  }
  text=clip(text,460);
  const eventId=randomUUID();
  this.store.transaction(()=>{for(const row of rows)this.store.db.prepare("UPDATE announcements SET state='sending',session=?,delivery_id=? WHERE id=? AND state='pending'").run(session,eventId,row.id);});
  return{eventId,text,ids:rows.map(row=>row.id)};
 }
 acknowledge(session:string,eventId:string){
  this.store.db.prepare("UPDATE announcements SET state='delivered',delivered=? WHERE session=? AND delivery_id=? AND state='sending'").run(Date.now(),session,eventId);
 }
 uncertain(session:string,eventId?:string){
  if(eventId)this.store.db.prepare("UPDATE announcements SET state='uncertain' WHERE session=? AND delivery_id=? AND state='sending'").run(session,eventId);
  else this.store.db.prepare("UPDATE announcements SET state='uncertain' WHERE session=? AND state='sending'").run(session);
 }
}
