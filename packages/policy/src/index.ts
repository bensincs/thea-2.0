import { randomUUID } from "node:crypto";
import type { ExtensionFactory } from "@earendil-works/pi-coding-agent";
import type { Store } from "@thea/db";
import type { Approval } from "@thea/shared";

export function redact(text: string): string {
  return text.replace(/Bearer\s+[^\s"']+/gi, "Bearer [redacted]")
    .replace(/\bgh[pousr]_[A-Za-z0-9_]+\b/g, "[redacted GitHub token]")
    .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/g, "[redacted token]");
}
export class Approvals {
  constructor(private store: Store, private changed: (approval: Approval) => void = () => {}) {}
  list(): Approval[] { return this.store.db.prepare("SELECT * FROM approvals WHERE status='pending' ORDER BY time").all() as unknown as Approval[]; }
  request(action: string): Approval {
    const safe = redact(action).slice(0,2000);
    const previous = this.list().find(row => row.action === safe);
    if (previous) return previous;
    const approval: Approval = { id: randomUUID(), action: safe, status: "pending", time: Date.now() };
    this.store.transaction(()=>{this.store.db.prepare("INSERT INTO approvals VALUES(?,?,?,?)").run(approval.id, approval.action, approval.status, approval.time);this.store.autonomousEvent("approval",approval.id,approval);});
    this.changed(approval); return approval;
  }
  auditTool(name:string,error:boolean){this.store.decision("thea","brain","tool",{name,error});}
  approve(id:string){
    const approval=this.list().find(row=>row.id===id);if(!approval)return;
    approval.status="approved";
    this.store.transaction(()=>{this.store.db.prepare("UPDATE approvals SET status='approved' WHERE id=?").run(id);this.store.decision("thea",id,"approve_request");this.store.autonomousEvent("approval",id,approval);});
    this.changed(approval);return approval;
  }
  dismiss(id: string,actor="owner") {
    const approval = this.list().find(row => row.id === id);
    if (!approval) return;
    approval.status = "dismissed";
    this.store.transaction(()=>{this.store.db.prepare("UPDATE approvals SET status='dismissed' WHERE id=?").run(id);this.store.decision(actor,id,"dismiss_request");this.store.autonomousEvent("approval",id,approval);});
    this.changed(approval);
  }
}
// The owner delegated operational authority to Thea. Audit tools without imposing
// a human-approval gate or read-only allowlist.
export const BRAIN_TOOLS=["read","bash","edit","write","grep","find","ls","codemode","tool_search","repo_status","request_approval","list_approvals","approve_request"] as const;
export const approvals=(service:Approvals):ExtensionFactory=>pi=>{
  pi.on("tool_execution_end",event=>{service.auditTool(event.toolName,!!event.isError);});
};
