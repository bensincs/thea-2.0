import { DatabaseSync } from "node:sqlite";
import { mkdirSync, chmodSync } from "node:fs";
import { dirname } from "node:path";
import { randomUUID, createHash } from "node:crypto";
import type { Turn, Speaker, ServerEvent, Update, Job, Approval } from "@thea/shared";

export class Store {
  readonly db: DatabaseSync;
  constructor(path: string) {
    if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    this.db = new DatabaseSync(path);
    if (path !== ":memory:") chmodSync(path, 0o600);
    this.db.exec(`
      PRAGMA journal_mode=WAL;
      PRAGMA foreign_keys=ON;
      PRAGMA busy_timeout=5000;
      CREATE TABLE IF NOT EXISTS migrations (version INTEGER PRIMARY KEY);
    `);
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=1").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE live_sessions (id TEXT PRIMARY KEY, owner TEXT NOT NULL, state TEXT NOT NULL, created INTEGER NOT NULL);
        CREATE TABLE received_events (session TEXT NOT NULL, event_id TEXT NOT NULL, PRIMARY KEY(session,event_id));
        CREATE TABLE turns (id TEXT PRIMARY KEY, session TEXT NOT NULL, speaker TEXT NOT NULL, text TEXT NOT NULL, time INTEGER NOT NULL, complete INTEGER NOT NULL);
        CREATE TABLE delegations (session TEXT NOT NULL, id TEXT NOT NULL, status TEXT NOT NULL, received INTEGER NOT NULL, answered INTEGER, PRIMARY KEY(session,id));
        CREATE TABLE events (id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL, data TEXT NOT NULL);
        INSERT INTO migrations VALUES(1);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=2").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        ALTER TABLE delegations ADD COLUMN request TEXT;
        ALTER TABLE delegations ADD COLUMN settled INTEGER;
        ALTER TABLE delegations ADD COLUMN first_output INTEGER;
        CREATE TABLE approvals (id TEXT PRIMARY KEY, action TEXT NOT NULL, status TEXT NOT NULL, time INTEGER NOT NULL);
        INSERT INTO migrations VALUES(2);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=3").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE jobs (id TEXT PRIMARY KEY, task_id INTEGER UNIQUE, state TEXT NOT NULL, data TEXT NOT NULL, request_key TEXT UNIQUE, board_status TEXT NOT NULL DEFAULT 'pending', dirty INTEGER NOT NULL DEFAULT 1);
        CREATE TABLE questions (id TEXT PRIMARY KEY, job_id TEXT NOT NULL REFERENCES jobs(id), kind TEXT NOT NULL, question TEXT NOT NULL, answer TEXT, approved INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE webhook_receipts (digest TEXT PRIMARY KEY, time INTEGER NOT NULL);
        INSERT INTO migrations VALUES(3);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=4").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE runs (job_id TEXT NOT NULL REFERENCES jobs(id), attempt INTEGER NOT NULL, token_hash TEXT NOT NULL, active INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY(job_id,attempt));
        CREATE TABLE worker_reports (job_id TEXT NOT NULL, attempt INTEGER NOT NULL, request_id TEXT NOT NULL, response TEXT NOT NULL, PRIMARY KEY(job_id,attempt,request_id));
        CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT INTO migrations VALUES(4);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=5").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE autonomy_snapshots (source TEXT NOT NULL, entity TEXT NOT NULL, fingerprint TEXT NOT NULL, PRIMARY KEY(source,entity));
        CREATE TABLE autonomy_inbox (id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, entity TEXT NOT NULL, payload TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', created INTEGER NOT NULL, batch_id TEXT, recovery_for INTEGER UNIQUE, error TEXT);
        CREATE TABLE autonomy_runs (id TEXT PRIMARY KEY, state TEXT NOT NULL, started INTEGER NOT NULL, finished INTEGER, response TEXT);
        CREATE TABLE decisions (id TEXT PRIMARY KEY, actor TEXT NOT NULL, entity TEXT NOT NULL, action TEXT NOT NULL, details TEXT NOT NULL, time INTEGER NOT NULL);
        INSERT INTO migrations VALUES(5);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=6").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE announcements (id INTEGER PRIMARY KEY AUTOINCREMENT, event_key TEXT UNIQUE NOT NULL, job_id TEXT NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL, priority INTEGER NOT NULL, state TEXT NOT NULL DEFAULT 'pending', created INTEGER NOT NULL, session TEXT, delivery_id TEXT, delivered INTEGER);
        CREATE INDEX announcements_pending ON announcements(state,created);
        INSERT INTO migrations VALUES(6);
        COMMIT;
      `);
    }
    if (!this.db.prepare("SELECT version FROM migrations WHERE version=7").get()) {
      this.db.exec(`
        BEGIN IMMEDIATE;
        CREATE TABLE whatsapp_inbox (id TEXT PRIMARY KEY, jid TEXT NOT NULL, text TEXT NOT NULL, received INTEGER NOT NULL, state TEXT NOT NULL, answer TEXT);
        CREATE TABLE whatsapp_outbox (id TEXT PRIMARY KEY, reply_to TEXT NOT NULL, jid TEXT NOT NULL, text TEXT NOT NULL, state TEXT NOT NULL, created INTEGER NOT NULL, message_id TEXT UNIQUE);
        INSERT INTO migrations VALUES(7);
        COMMIT;
      `);
    }
    this.db.prepare("UPDATE announcements SET state='uncertain' WHERE state='sending'").run();
    // Never replay an action whose outcome may have been lost during a restart.
    this.db.exec("UPDATE live_sessions SET state='closed'; UPDATE turns SET complete=1; UPDATE delegations SET status='uncertain' WHERE status='pending';");
  }
  transaction<T>(operation:()=>T):T {
    if(this.db.isTransaction)return operation();
    this.db.exec("BEGIN IMMEDIATE");
    try{const value=operation();this.db.exec("COMMIT");return value;}catch(error){this.db.exec("ROLLBACK");throw error;}
  }
  decision(actor:string,entity:string,action:string,details:object={}){
    this.db.prepare("INSERT INTO decisions VALUES(?,?,?,?,?,?)").run(randomUUID(),actor,entity,action,JSON.stringify(details),Date.now());
  }
  autonomousEvent(source:"job"|"approval",entity:string,payload:Job|Approval){
    const semantic=source==="job"?((job:Job)=>({id:job.id,title:job.title,repo:job.repo,cwd:job.cwd,useWorktree:job.useWorktree,prompt:job.prompt,state:job.state,update:job.update,result:job.result,error:job.error,approvalRequired:job.approvalRequired,question:job.question}))(payload as Job):payload;
    const fingerprint=createHash("sha256").update(JSON.stringify(semantic)).digest("hex");
    this.transaction(()=>{
      const previous=this.db.prepare("SELECT fingerprint FROM autonomy_snapshots WHERE source=? AND entity=?").get(source,entity);
      if(previous?.fingerprint===fingerprint)return;
      this.db.prepare("INSERT INTO autonomy_snapshots VALUES(?,?,?) ON CONFLICT(source,entity) DO UPDATE SET fingerprint=excluded.fingerprint").run(source,entity,fingerprint);
      this.db.prepare("INSERT INTO autonomy_inbox(source,entity,payload,created) VALUES(?,?,?,?)").run(source,entity,JSON.stringify(payload),Date.now());
      if(source==="job")this.queueAnnouncement(payload as Job);
    });
  }
  queueAnnouncement(job:Job){
    let key:string|undefined,kind="question",text="",priority=2;
    if(job.state==="done"){key=job.id+":done";kind="done";priority=1;text=job.title+" finished."+(job.result?" "+job.result.slice(0,240):"");}
    else if(job.state==="failed"){key=job.id+":failed:"+(job.run?.attempt||0);kind="failed";priority=3;text=job.title+" failed. "+job.update.slice(0,200);}
    else if(job.state==="needs_you"&&(job.approvalRequired||job.question&&!job.question.answer)){
      key=job.id+":question:"+(job.question?.id||"approval");text=job.title+" needs attention. "+(job.question?.text.slice(0,220)||"A decision is pending.");
    }
    this.transaction(()=>{
      this.db.prepare("UPDATE announcements SET state='superseded' WHERE job_id=? AND state='pending' AND event_key<>?").run(job.id,key||"");
      if(key)this.db.prepare("INSERT OR IGNORE INTO announcements(event_key,job_id,kind,text,priority,created) VALUES(?,?,?,?,?,?)").run(key,job.id,kind,text,priority,Date.now());
    });
  }
  session(id: string) { return this.db.prepare("SELECT owner,state FROM live_sessions WHERE id=?").get(id) as { owner: string; state: string } | undefined; }
  reserve(id: string, owner: string) { this.db.prepare("INSERT INTO live_sessions VALUES(?,?,?,?)").run(id, owner, "opening", Date.now()); }
  cancel(id: string, owner: string) {
    const row = this.session(id);
    if (row && row.owner !== owner) throw new Error("Not the session owner.");
    this.db.prepare("INSERT INTO live_sessions VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET state='closed'").run(id, owner, "closed", Date.now());
  }
  sessionState(id: string, state: string) { this.db.prepare("UPDATE live_sessions SET state=? WHERE id=?").run(state, id); }
  receive(session: string, eventId: string): boolean {
    return this.db.prepare("INSERT OR IGNORE INTO received_events VALUES(?,?)").run(session, eventId).changes === 1;
  }
  delegate(session: string, id: string): boolean {
    return this.db.prepare("INSERT OR IGNORE INTO delegations(session,id,status,received,answered) VALUES(?,?,?, ?,NULL)").run(session, id, "pending", Date.now()).changes === 1;
  }
  answered(session: string, id: string, status: "sent" | "uncertain" | "superseded" | "stopped") {
    this.db.prepare("UPDATE delegations SET status=?,answered=? WHERE session=? AND id=?").run(status, Date.now(), session, id);
  }
  settled(session: string, id: string, request: string) {
    this.db.prepare("UPDATE delegations SET request=?,settled=? WHERE session=? AND id=?").run(request, Date.now(), session, id);
  }
  firstOutput(session: string, id: string) {
    this.db.prepare("UPDATE delegations SET first_output=COALESCE(first_output,?) WHERE session=? AND id=?").run(Date.now(), session, id);
  }
  turn(session: string, speaker: Speaker, key: string, text: string, complete: boolean): Turn {
    const id = session + ":" + speaker + ":" + key;
    this.db.prepare("INSERT INTO turns VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET text=excluded.text,complete=excluded.complete").run(id, session, speaker, text, Date.now(), Number(complete));
    return this.getTurn(id)!;
  }
  /** Corrects who said a turn, once the sound has shown it. */
  speaker(id: string, speaker: Speaker) { this.db.prepare("UPDATE turns SET speaker=? WHERE id=?").run(speaker, id); }
  getTurn(id: string): Turn | undefined {
    const row = this.db.prepare("SELECT * FROM turns WHERE id=?").get(id);
    return row ? { ...row, complete: Boolean(row.complete) } as unknown as Turn : undefined;
  }
  turns(limit = 50): Turn[] {
    return (this.db.prepare("SELECT * FROM turns ORDER BY rowid DESC LIMIT ?").all(limit) as unknown as Turn[]).reverse().map(row => ({ ...row, complete: Boolean(row.complete) }));
  }
  event(update: Update): ServerEvent {
    const row = this.db.prepare("INSERT INTO events(type,data) VALUES(?,?)").run(update.type, JSON.stringify(update.data));
    return { ...update, id: Number(row.lastInsertRowid) };
  }
  events(after: number): ServerEvent[] {
    return this.db.prepare("SELECT * FROM events WHERE id>? ORDER BY id LIMIT 1000").all(after).map(row => ({ id: Number(row.id), type: row.type, data: JSON.parse(String(row.data)) } as ServerEvent));
  }
  lastEventId(): number { return Number(this.db.prepare("SELECT COALESCE(MAX(id),0) AS id FROM events").get()!.id); }
  newTurnKey() { return randomUUID(); }
  close() { this.db.close(); }
}
export { Identity, IdentityError } from "./identity.js";
export { Style, StyleError } from "./style.js";
