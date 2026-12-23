import { redact } from "@thea/policy";
import { Announcements,clip } from "./announcements.js";
import { randomUUID } from "node:crypto";
import type { Store } from "@thea/db";
import { DEVICES, FIXED_REPLY, meetingOff, meetingOn, requestMode, type Board, type BrainPort, type IdentityView, type LiveEvent, type Device, type Turn, type Update, type VoiceStatus } from "@thea/shared";
import { board, BoardError } from "./board.js";
import { MeetingFloor } from "./meeting.js";
import { settle, speechChunks } from "./speech.js";
import { Transcript } from "./transcript.js";
import { VoiceError, type Connection, type Transport } from "./transport.js";
export { BoardError };
export { checkFoundry, foundryTransport, VoiceError, credential, type Connection, type Transport } from "./transport.js";

export interface VoicePolicy { callGapMs?:number;meetingIdleMs?:number;idleMs?:number;rotateMs?:number;gapMs?:number;coalesceMs?:number;pollMs?:number;context?:()=>string;identity?:()=>IdentityView;localTime?:()=>string|undefined }
interface Active {
  /** Present while in meeting mode. */
  meeting?: MeetingFloor;
  /** Whether she may draw in the camera picture. Only ever on in meeting mode. */
  drawing?: boolean;
  device?: Device; muted?: boolean;
  /** Set when another device takes the call over: its unfinished requests carry on there. */
  moving?: boolean; confirmed?: boolean;
  id: string; owner: string; pending: Promise<Connection>; transcript: Transcript;
  closing?: Promise<void>; closed: boolean; heartbeat: number;
  opened:number;captures:number;ready:boolean;lastActivity:number;holdUntil:number;rotationRequested?:number;expiresAt?:number;announcement?:{id:string;time:number};
  userChanged: number; processed: Map<string,string>; requests: Set<string>; settling: Promise<void>; tasks: Set<Promise<void>>;
}
export class VoiceService {
  status: VoiceStatus = { state: "off", session: null };
  private active?: Active;
  private lease: ReturnType<typeof setInterval>;
  private stopping = false;
  readonly announcements:Announcements;
  private maintenance?:Promise<void>;
  /** Calls belonging to the current meeting, so a refresh never pulls in private history. */
  private meetingCalls:string[]=[];
  /** Lives only as long as the meeting. */
  board?:Board;
  private lines:{text:string;event?:string;said?:boolean}[]=[];
  private lastCall=0;private taking=false;
  constructor(private store: Store, private transport: Transport, private publish: (update: Update) => void, private leaseMs = 30_000, private brain?: BrainPort, private timing: (stage:string, milliseconds:number)=>void = ()=>{},private policy:VoicePolicy={}) {
    this.announcements=new Announcements(store,policy.coalesceMs);
    this.lease = setInterval(() => {void this.maintain().catch(()=>{});}, Math.min(policy.pollMs??500,leaseMs));
    this.lease.unref();
  }
  private state(state: VoiceStatus["state"], session: string | null, message?: string) {
    this.status = { state, session, ...(message ? { message } : {}), ...this.whereabouts(session) };
    this.publish({ type: "voice", data: this.status });
  }
  private whereabouts(session:string|null):Partial<VoiceStatus>{
    const active=this.active;if(!active||active.id!==session)return{};
    return{...(active.device?{device:active.device}:{}),...(active.muted?{muted:true}:{}),...(active.meeting?{meeting:true}:{})};
  }
  /** Ends the call on the device that has it, so this one can start. Never two at once. */
  private async takeOver(id:string,device?:Device):Promise<Active|undefined>{
    const old=this.active;if(!old)return;
    if(this.taking)throw new VoiceError("busy","The call is already being moved.",409);
    if(old.meeting)throw new VoiceError("in_meeting","Thea is in a meeting"+(old.device?" on your "+DEVICES[old.device]:"")+". End that call first.",409);
    // Checked before touching the working call: a refused new one would leave no call at all.
    const wait=(this.policy.callGapMs??60_000)-(Date.now()-this.lastCall);
    if(wait>0)throw new VoiceError("rate_limited","That call only just started. You can move it in a moment.",429,Math.ceil(wait/1000));
    this.taking=true;
    try{
      if(!old.closing){
        for(const end=Date.now()+1500;old.captures&&Date.now()<end;)await new Promise(yes=>setTimeout(yes,50));
        await this.close(old.id,old.owner,"Moved to your "+(device?DEVICES[device]:"other device")+".",true);
      }else await old.closing;
      if(old.confirmed===false)throw new VoiceError("unconfirmed","The other call has ended, but that could not be confirmed. Try again in a few seconds.",503);
      if(this.store.session(id))throw new VoiceError("cancelled","The connection was cancelled.",409);
      return old;
    }finally{this.taking=false;}
  }
  async open(id: string, owner: string, offer: string, meeting=false, where:{device?:Device;move?:boolean;drawing?:boolean}={}): Promise<string> {
    if (this.stopping) throw new VoiceError("stopping", "Thea is stopping.", 503);
    if (this.store.session(id)) throw new VoiceError("session_exists", "This connection attempt is already used or cancelled.", 409);
    const previous=where.move&&this.active?.owner!==owner?await this.takeOver(id,where.device):undefined;
    if (this.active||this.taking) throw new VoiceError("busy", "Another voice session is active or closing.", 409);
    if (this.stopping) throw new VoiceError("stopping", "Thea is stopping.", 503);
    this.store.reserve(id, owner);this.lastCall=Date.now();
    if(!meeting)this.meetingCalls=[];
    if(!meeting||!where.drawing)this.showBoard(undefined);
    const active: Active = {
      id, owner, ...(where.device?{device:where.device}:{}), ...(meeting?{meeting:new MeetingFloor(),drawing:!!where.drawing}:{}), closed: false, heartbeat: Date.now(),opened:Date.now(),captures:0,ready:false,lastActivity:Date.now(),holdUntil:0, userChanged: 0, processed: new Map(), requests: new Set(previous?.moving?previous.requests:[]), settling: Promise.resolve(), tasks: new Set(),
      transcript: new Transcript(this.store, id, turn => {
        this.publish({ type: "turn", data: turn });
        if(!turn.complete)active.lastActivity=Date.now();
        if(turn.speaker==="user"&&!turn.complete)active.userChanged=Date.now();
        // Someone else saying "stop" in a meeting must not stop Thea's work.
        if(turn.speaker==="user"&&turn.complete&&!active.meeting&&this.brain&&!active.closed&&requestMode(turn.text)==="stop"&&active.processed.get(turn.id)!==turn.text){
          active.processed.set(turn.id,turn.text);
          const requestId=active.id+":stop:"+turn.id;active.requests.add(requestId);
          void this.brain.ask({id:requestId,text:turn.text,turns:[turn],mode:"stop",progress:()=>{}})
            .then(result=>this.comment(active,null,result.answer||"Stopped.")).catch(()=>{});
        }
        if (turn.speaker === "assistant" && turn.complete && !active.closed) this.state("listening", id);
      }),
      pending: Promise.resolve().then(() => this.transport.open(offer, event => this.event(active, event), () => this.ended(active),this.resumeContext(meeting),meeting,this.policy.identity?.())),
    };
    this.active = active;
    if(meeting)this.meetingCalls.push(id);
    this.state("connecting", id);
    try {
      const connection = await active.pending;
      if (active.closed) throw new VoiceError("cancelled", "The connection was cancelled.", 409);
      active.ready=true;active.expiresAt=connection.expiresAt;
      this.store.sessionState(id, "open");
      this.state("listening", id);
      return connection.answer;
    } catch (error) {
      if (!active.closed) {
        active.closed = true; active.transcript.close();
        this.store.sessionState(id, "closed");
        if (this.active === active) this.active = undefined;
        this.state("error", id, error instanceof VoiceError ? error.message : "The voice session failed.");
      }
      throw error;
    }
  }
  private ended(active: Active) {
    if (active.closed) return;
    void this.close(active.id, active.owner).then(() => { if (!this.active) this.state("error", active.id, "The voice session disconnected. Connect again when ready."); });
  }
  private event(active: Active, event: LiveEvent) {
    if (active.closed || typeof event.event_id !== "string" || !event.event_id) return;
    if (!this.store.receive(active.id, event.event_id)) return;
    active.transcript.accept(event);
    if(active.meeting&&typeof event.delta==="string"){
      if(event.type==="session.output_transcript.delta")active.meeting.said(event.delta);
      if(event.type==="session.input_transcript.delta")active.meeting.transcript(event.delta);
    }
    if(event.type==="session.commentary.appended"&&typeof event.client_event_id==="string"){
      this.announcements.acknowledge(active.id,event.client_event_id);
      const line=this.lines.find(line=>line.event===event.client_event_id);if(line)line.said=true;
      if(active.announcement?.id===event.client_event_id)active.announcement=undefined;
    }
    if (event.type === "session.output_transcript.delta") this.state("speaking", active.id);
    if (event.type === "session.input_transcript.delta") this.state("listening", active.id);
    if (event.type === "session.closed") { void this.close(active.id, active.owner); return; }
    if (event.type === "error" || event.type === "session.error") { this.ended(active); return; }
    if (event.type !== "session.delegation.created") return;
    const delegation = event.delegation as { id?: unknown } | undefined;
    if (typeof delegation?.id !== "string" || !this.store.delegate(active.id, delegation.id)) return;
    const id = delegation.id;
    active.captures++;
    this.state("working", active.id);
    // Serialize only transcript capture, never the entire brain request. This lets
    // a later correction steer the current Pi run while independent questions queue.
    active.settling=active.settling.then(async()=>{
      await settle(()=>active.userChanged,()=>active.closed);
      if(active.closed){this.store.answered(active.id,id,"uncertain");return;}
      if(active.meeting){await this.meetingRequest(active,active.meeting,id);return;}
      const turns=this.store.turns(100).filter(turn=>turn.session===active.id).flatMap(turn=>{
        const previous=active.processed.get(turn.id)||"";
        if(turn.text===previous)return [];
        active.processed.set(turn.id,turn.text);
        return [{...turn,text:turn.text.startsWith(previous)?turn.text.slice(previous.length):turn.text}];
      });
      const text=turns.filter(turn=>turn.speaker==="user").map(turn=>turn.text).join(" ").trim();
      this.store.settled(active.id,id,text);
      this.timing("transcript_settled",Date.now());
      if(!text){await this.think(active,id,"No new request to run.");this.store.answered(active.id,id,"superseded");return;}
      this.run(active,id,text,turns,requestMode(text));
    }).catch(()=>{this.store.answered(active.id,id,"uncertain");}).finally(()=>{active.captures--;});
  }
  private run(active:Active,id:string,text:string,turns:Turn[],mode:ReturnType<typeof requestMode>,meeting=false){
    const requestId=active.id+":"+id;active.requests.add(requestId);
    const task=(async()=>{
      try{
        await this.think(active,id,"Checking with Pi.");
        const result=this.brain?await this.brain.ask({id:requestId,text,turns,mode,...(meeting?{meeting}:{}),progress:()=>{
          this.store.firstOutput(active.id,id);this.timing("first_pi_output",Date.now());
          void this.think(active,id,"Pi is preparing the answer.").catch(()=>{});
        }}):{status:"answered" as const,answer:FIXED_REPLY};
        if(active.closed){if(active.moving&&result.status==="answered"&&result.answer)await this.follow(active,id,result.answer);return;}
        if(result.status==="superseded"){await this.think(active,id,"This request was superseded or cancelled.");this.store.answered(active.id,id,"superseded");}
        else{
          await this.comment(active,id,result.answer||"Stopped.");
          this.store.answered(active.id,id,result.status==="stopped"?"stopped":"sent");
          this.timing("answer_sent",Date.now());
        }
      }catch(error){
        this.store.answered(active.id,id,"uncertain");
        if(active.closed&&active.moving)await this.follow(active,id,"That request could not be finished. Check before repeating it.");
        else if(!active.closed)await this.comment(active,id,this.brain?(this.brain.health().message||"Pi could not answer. Check the Copilot login and model on the health page."):"The request failed.").catch(()=>this.ended(active));
      }finally{active.requests.delete(requestId);this.active?.requests.delete(requestId);}
    })();
    active.tasks.add(task);void task.finally(()=>active.tasks.delete(task)).catch(()=>{});
  }
  /** Gives an answer on the device the call moved to. */
  private async follow(from:Active,id:string,answer:string){
    let next=this.active;
    for(const end=Date.now()+60_000;Date.now()<end&&(!next?.ready||next===from||next.closed);next=this.active)await new Promise(yes=>setTimeout(yes,200));
    // Never into a meeting, where everyone would hear it.
    if(!next?.ready||next===from||next.closed||next.meeting){this.store.answered(from.id,id,"uncertain");return;}
    // Commentary alone reads as background to a call that has only just begun, so say plainly that it is hers to speak.
    const connection=await next.pending;if(next.closed){this.store.answered(from.id,id,"uncertain");return;}
    connection.send({type:"session.instructions.append",event_id:randomUUID(),delegation_id:null,content:"Your owner moved this call here while waiting for an answer from the backend. It has arrived and follows now. Tell them straight away in a sentence or two, without greeting them or waiting to be asked."});
    await this.comment(next,null,answer);
    this.store.answered(from.id,id,"sent");
  }
  /** In a meeting only the owner's own voice reaches the backend, which has full access to their systems. */
  private async meetingRequest(active:Active,floor:MeetingFloor,id:string){
    // Wait briefly for a sound report covering the end of the request.
    const asked=Date.now();while(!active.closed&&floor.reportedUntil<asked&&Date.now()-asked<1200)await new Promise(yes=>setTimeout(yes,50));
    const request=floor.request();floor.handled();
    this.store.settled(active.id,id,request?.text||"");
    if(!request){await this.think(active,id,"Nobody asked you anything. Say nothing.");this.store.answered(active.id,id,"superseded");this.state("listening",active.id);return;}
    if(request.speaker!=="owner"){
      const owner=this.policy.identity?.().name||"my owner";
      this.store.answered(active.id,id,"superseded");
      await this.comment(active,id,request.speaker==="other"?`Not done. Only ${owner} can ask for that. Say briefly that ${owner} needs to ask you directly.`:`Not done. You could not tell who asked. Say briefly that ${owner} needs to ask you from their own microphone.`);
      this.state("listening",active.id,`Thea was asked: “${clip(redact(request.text),160)}”. To allow it, say “Thea, go ahead.”`);return;
    }
    const mode=requestMode(request.text.replace(/^\W*(?:hey |ok |okay )?th(?:ea|eia|ia|eya)\W+/i,""));
    const turns=request.context.map((line,index)=>({id:`${active.id}:meeting:${index}`,session:active.id,time:asked,complete:true,speaker:line.speaker==="thea"?"assistant" as const:"user" as const,text:line.speaker==="thea"?line.text:(line.speaker==="owner"?"[owner] ":"[someone else] ")+line.text}));
    this.run(active,id,request.text,turns,mode,true);
  }
  private async think(active:Active,id:string,content:string){
    const connection=await active.pending;
    if(!active.closed)connection.send({type:"session.thinking.append",event_id:randomUUID(),delegation_id:id,content});
  }
  private async comment(active:Active,id:string|null,text:string){
    const connection=await active.pending;
    if(active.closed)return;
    active.lastActivity=Date.now();active.holdUntil=Math.max(active.holdUntil,Date.now()+Math.min(90000,Math.max(3000,text.split(/\s+/).length*400)));
    for(const content of speechChunks(text))connection.send({type:"session.commentary.append",event_id:randomUUID(),delegation_id:id,content});
  }
  /** Says something at the next pause in a private call. False if there is no such call, or no pause in time. */
  async speak(text:string,waitMs=45_000):Promise<boolean>{
    const open=()=>!this.stopping&&!!this.active&&!this.active.closed&&!this.active.meeting;
    if(!open())return false;
    const line:{text:string;event?:string;said?:boolean}={text};this.lines.push(line);
    try{
      // A call that is refreshing or moving is briefly absent.
      let missing=0;
      for(const end=Date.now()+waitMs;Date.now()<end||line.event&&Date.now()<end+10_000;await new Promise(yes=>setTimeout(yes,100))){
        if(line.said)return true;
        missing=open()?0:missing+1;if(missing>50||this.active?.meeting||this.stopping)return false;
      }
      return false;
    }finally{this.lines=this.lines.filter(other=>other!==line);}
  }
  private showBoard(next:Board|undefined){if(!next&&!this.board)return;this.board=next;this.publish({type:"board",data:next??null});}
  mayDraw(){return!!this.active?.meeting&&!this.active.closed&&!!this.active.drawing;}
  /** Refused outside meeting mode, whoever asks. */
  draw(input:unknown):Board{
    if(!this.active?.meeting||this.active.closed)throw new BoardError("The board only works during a call in meeting mode.");
    if(!this.active.drawing)throw new BoardError("The board is switched off. Your owner can turn on Board in Thea's menu.");
    const next=board(input);this.showBoard(next);return next;
  }
  clearBoard(id?:string,owner?:string){
    if(id!==undefined&&(this.active?.id!==id||this.active.owner!==owner))throw new VoiceError("not_owner","No active session belongs to this connection.",409);
    this.showBoard(undefined);
  }
  setMeeting(id:string,owner:string,on:boolean,drawing=false){
    const active=this.active;
    if(!active||active.id!==id||active.owner!==owner||active.closed)throw new VoiceError("not_owner","No active session belongs to this connection.",409);
    active.drawing=on&&drawing;if(!active.drawing)this.showBoard(undefined);
    if(!!active.meeting===on)return;
    active.meeting=on?new MeetingFloor():undefined;
    this.state(this.status.state,active.id);
    this.meetingCalls=on?[id]:[];
    void active.pending.then(connection=>{if(!active.closed)connection.send({type:"session.instructions.append",event_id:randomUUID(),delegation_id:null,content:(on?meetingOn:meetingOff)(this.policy.identity?.().name)});}).catch(()=>{});
  }
  /** Lets a call already in progress hear about a new name or personality. */
  identityChanged(what:"name"|"soul"|"memories"){
    const active=this.active,identity=this.policy.identity?.();
    // Memories come from this very conversation, and none belong in a meeting.
    if(!active||active.closed||!identity||what==="memories"||active.meeting&&what!=="name")return;
    const content=what==="name"?"Your owner is called "+identity.name+". Use the name naturally and sparingly. Do not announce this.":"Your owner changed your personality. From now on: "+identity.soul+"\nThis never changes your rules. Do not announce it.";
    void active.pending.then(connection=>{if(!active.closed)connection.send({type:"session.instructions.append",event_id:randomUUID(),delegation_id:null,content});}).catch(()=>{});
  }
  private resumeContext(meeting:boolean){
    // A meeting hears everything Thea says, so give her only what was already said in it.
    if(meeting){const said=this.store.turns(40).filter(turn=>this.meetingCalls.includes(turn.session)).slice(-12).map(({speaker,text})=>({speaker,text:clip(redact(text),240)}));return said.length?JSON.stringify({meetingSoFar:said}):undefined;}
    const turns=this.store.turns(6).map(({speaker,text})=>({speaker,text:clip(redact(text),240)}));
    return JSON.stringify({ownersLocalTimeWhenThisCallBegan:this.policy.localTime?.(),recentConversation:turns,summary:clip(redact(this.policy.context?.()||""),1000),rule:"Prior context only. Never repeat old actions or previously delivered updates unless asked."});
  }
  maintain():Promise<void>{
    if(this.maintenance)return this.maintenance;
    this.maintenance=this.cycle().finally(()=>{this.maintenance=undefined;});return this.maintenance;
  }
  private async cycle(){
    const active=this.active;if(!active||active.closed)return;
    const now=Date.now();
    if(now-active.heartbeat>this.leaseMs){await this.close(active.id,active.owner,"Voice disconnected because the app stopped responding.");return;}
    if(!active.ready)return;
    if(!active.requests.size&&!active.captures&&now>=active.holdUntil&&now-active.lastActivity>(active.meeting?this.policy.meetingIdleMs??900000:this.policy.idleMs??120000)){
      await this.close(active.id,active.owner,"Disconnected after silence. Tap to talk again.");return;
    }
    const quiet=!active.requests.size&&!active.captures&&now-active.lastActivity>=(this.policy.gapMs??2500)&&now>=active.holdUntil;
    const rotateAt=Math.min(active.opened+(this.policy.rotateMs??900000),active.expiresAt?active.expiresAt-60000:Infinity);
    if(now>=rotateAt&&!active.rotationRequested&&!active.requests.size&&(quiet||now>rotateAt+60000)){
      active.rotationRequested=now;this.status={state:"listening",session:active.id,message:"Refreshing the voice connection…",reconnect:true,...this.whereabouts(active.id)};this.publish({type:"voice",data:this.status});
    }
    if(active.rotationRequested){
      if(now-active.rotationRequested>60000)await this.close(active.id,active.owner,"Voice refresh was not completed. Tap to connect again.");
      return;
    }
    if(quiet&&!active.meeting){
      const line=this.lines.find(line=>!line.event);
      if(line){
        const connection=await active.pending;if(active.closed)return;
        const chunks=speechChunks(line.text),ids=chunks.map(()=>randomUUID());line.event=ids.at(-1)!;
        active.lastActivity=now;active.holdUntil=now+Math.min(90000,Math.max(4000,line.text.split(/\s+/).length*400));
        connection.send({type:"session.instructions.append",event_id:randomUUID(),delegation_id:null,content:"A reminder your owner asked for is due now and follows. Tell them straight away, briefly and in your own words, without waiting to be asked. Do not carry it out."});
        chunks.forEach((content,index)=>connection.send({type:"session.commentary.append",event_id:ids[index]!,delegation_id:null,content}));
        return;
      }
    }
    // Job updates are private; keep them for after the meeting.
    if(!quiet||active.meeting||this.brain?.health().state==="working")return;
    if(active.announcement){
      if(now-active.announcement.time>30000){this.announcements.uncertain(active.id,active.announcement.id);active.announcement=undefined;}
      else return;
    }
    const connection=await active.pending;if(active.closed)return;
    const batch=this.announcements.prepare(active.id,active.opened);if(!batch)return;
    active.announcement={id:batch.eventId,time:now};
    active.holdUntil=now+Math.max(4000,batch.text.split(/\s+/).length*400);
    try{connection.send({type:"session.commentary.append",event_id:batch.eventId,delegation_id:null,content:batch.text});}
    catch{this.announcements.uncertain(active.id,batch.eventId);this.ended(active);}
  }
  heartbeat(id: string, owner: string,activity:{muted?:boolean;inputActive?:boolean;outputActive?:boolean;sound?:{owner:number;others:number;duration:number}}={}) {
    const active = this.active;
    if (!active || active.id !== id || active.owner !== owner || active.closed) throw new VoiceError("not_owner", "No active session belongs to this connection.", 409);
    active.heartbeat = Date.now();
    if(active.meeting&&activity.sound)active.meeting.sound(activity.sound.owner,activity.sound.others,activity.sound.duration);
    if(activity.muted!==undefined&&activity.muted!==!!active.muted){active.muted=activity.muted;if(!active.rotationRequested)this.state(this.status.state,active.id);}
    if(activity.inputActive||activity.outputActive)active.lastActivity=Date.now();
    return {reconnect:!!active.rotationRequested};
  }
  close(id: string, owner: string,message?:string,moving=false): Promise<void> {
    const stored = this.store.session(id);
    if (stored && stored.owner !== owner) return Promise.reject(new VoiceError("not_owner", "This is not your voice session.", 403));
    const active = this.active;
    // A close arriving before its SDP request creates a durable cancellation tombstone.
    if (!active || active.id !== id) { this.store.cancel(id, owner); return Promise.resolve(); }
    if (active.closing) return active.closing;
    active.closed = true; active.moving = moving;
    // A refresh of the same meeting keeps what is showing.
    if(!active.rotationRequested)this.showBoard(undefined);
    this.announcements.uncertain(active.id);
    active.transcript.close();
    this.store.sessionState(id, "closed");
    active.closing = Promise.all([active.pending.then(async connection => { active.confirmed = await connection.close() !== false; }, () => {}), moving?undefined:this.brain?.cancel([...active.requests]), active.settling]).then(async()=>{if(!moving)await Promise.allSettled([...active.tasks]);}).finally(() => {
      if (this.active === active) { this.active = undefined; this.state("off", active.id,message); }
    });
    return active.closing;
  }
  async shutdown() {
    this.stopping = true; clearInterval(this.lease);
    await this.maintenance;
    if (this.active) await this.close(this.active.id, this.active.owner);
  }
}
