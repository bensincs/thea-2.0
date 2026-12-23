import { test } from "node:test";
import assert from "node:assert/strict";
import { Store } from "@thea/db";
import type { LiveEvent, Update } from "@thea/shared";
import { VoiceService, type Connection, type Transport } from "./index.js";
import { setTimeout as sleep } from "node:timers/promises";
function fixture(leaseMs?: number) {
  const store = new Store(":memory:"); const updates: Update[] = []; const sent: object[] = [];
  let receive!: (event: LiveEvent) => void; let ended!: () => void; let closed = 0;
  const connection: Connection = { answer: "v=0 answer", send: event => { sent.push(event); }, async close() { closed++; } };
  const transport: Transport = { async open(_offer, event, end) { receive = event; ended = end; return connection; } };
  const voice = new VoiceService(store, transport, update => updates.push(update), leaseMs);
  return { store, voice, sent, updates, connection, receive: (event: LiveEvent) => receive(event), ended: () => ended(), closed: () => closed, async dispose() { await voice.shutdown(); store.close(); } };
}
test("sideband persists transcript once and answers each delegation only once", async () => {
  const f = fixture();
  try {
    await f.voice.open("s","owner","v=0");
    f.receive({type:"session.input_transcript.delta",event_id:"t1",delta:"Hello",item_id:"u"});
    f.receive({type:"session.input_transcript.delta",event_id:"t1",delta:"Hello",item_id:"u"});
    f.receive({type:"session.input_transcript.delta",event_id:"t2",delta:" world",item_id:"u"});
    f.receive({type:"session.delegation.created",event_id:"e1",delegation:{id:"d"}});
    f.receive({type:"session.delegation.created",event_id:"e2",delegation:{id:"d"}});
    await sleep(700);
    assert.equal(f.store.turns()[0]?.text,"Hello world");
    assert.equal(f.sent.filter(event=>(event as {type:string}).type==="session.commentary.append").length,1);
    assert.equal(f.store.db.prepare("SELECT status FROM delegations").get()?.status,"sent");
    await f.voice.close("s","owner");
    assert.equal(f.store.turns()[0]?.complete,true);
    assert.equal(f.closed(),1);
    f.receive({type:"session.delegation.created",event_id:"late",delegation:{id:"late"}});
    assert.equal(f.sent.filter(event=>(event as {type:string}).type==="session.commentary.append").length,1);
  } finally { await f.dispose(); }
});
test("close before SDP and a second browser cannot take over an active session", async () => {
  const f=fixture();
  try {
    await f.voice.close("cancelled","owner");
    await assert.rejects(f.voice.open("cancelled","owner","v=0"),/cancelled/);
    await f.voice.open("s","owner","v=0");
    await assert.rejects(f.voice.open("other","someone","v=0"),/Another/);
    await assert.rejects(f.voice.close("s","someone"),/not your/);
    assert.equal(f.closed(),0);
  } finally { await f.dispose(); }
});
test("disconnect while opening releases the late connection exactly once", async () => {
  const store=new Store(":memory:"); let resolve!: (connection: Connection)=>void; let closed=0;
  const voice=new VoiceService(store,{open:()=>new Promise(yes=>{resolve=yes;})},()=>{});
  const opening=voice.open("s","o","v=0"); const rejected=assert.rejects(opening,/cancelled/);
  const close=voice.close("s","o");
  await sleep(0);
  resolve({answer:"v=0",send(){},async close(){closed++;}});
  await Promise.all([close,rejected]); assert.equal(closed,1);
  await voice.shutdown(); store.close();
});
test("a missing browser heartbeat closes the session without a tab-close notification", async () => {
  const f=fixture(15);
  try { await f.voice.open("s","o","v=0"); await sleep(65); assert.equal(f.closed(),1); assert.equal(f.voice.status.state,"off"); }
  finally {await f.dispose();}
});
test("a failed commentary send becomes uncertain and is never automatically retried", async () => {
 const f=fixture();
 try {
  f.connection.send=()=>{throw new Error("transport failed");};
  await f.voice.open("s","o","v=0");
  f.receive({type:"session.input_transcript.delta",event_id:"u1",delta:"Look up the repo",item_id:"u"});
  f.receive({type:"session.delegation.created",event_id:"e1",delegation:{id:"d"}});
  await sleep(700);
  assert.equal(f.store.db.prepare("SELECT status FROM delegations").get()?.status,"uncertain");
  assert.equal(f.closed(),1);
 } finally {await f.dispose();}
});
