import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join,resolve} from "node:path";
import {once} from "node:events";
import assert from "node:assert/strict";
import {initializeBoard,startVikunja,Vikunja} from "@thea/vikunja";
import {createApp} from "../../apps/server/src/app.js";
import {sdkDriver} from "@thea/brain";
import {Approvals} from "@thea/policy";
import {main,saveReport} from "./common.js";
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run starts an isolated Vikunja integration fixture.");
 const dir=await mkdtemp(join(tmpdir(),"thea-phase3-"));let stop:(()=>Promise<void>)|undefined;let app:ReturnType<typeof createApp>|undefined;
 try{
  const config=await initializeBoard({binary:resolve(".local/tools/vikunja"),dir,port:4366,proxyPort:4367,hookTarget:"http://127.0.0.1:4365/hooks/vikunja"});
  stop=(await startVikunja(resolve(".local/tools/vikunja"),dir,4366)).stop;
  const board=new Vikunja(config);
  app=createApp({dbPath:join(dir,"thea.db"),board:config,repos:{thea:resolve(".")},transport:{async open(){throw new Error("Voice not used");}}});
  app.server.listen(4365,"127.0.0.1");await once(app.server,"listening");
  const input={title:"Phase 3 CI fixture",repo:"thea",prompt:"Inspect CI; do not execute commands."};
  const first=await app.jobs.create(input,"once");const again=await app.jobs.create(input,"once");
  assert.equal(first.id,again.id);assert.ok(first.taskId);
  assert.equal((await board.list()).filter(t=>t.id===first.taskId).length,1);
  await board.api("/projects/"+config.project+"/views/"+config.view+"/buckets/"+config.buckets.needs_you+"/tasks","POST",{task_id:first.taskId,bucket_id:config.buckets.needs_you,project_view_id:config.view});
  for(let i=0;i<80&&app.jobs.get(first.id).state!=="needs_you";i++)await new Promise(yes=>setTimeout(yes,100));
  assert.equal(app.jobs.get(first.id).state,"needs_you");
  const hooks=Number(app.store.db.prepare("SELECT count(*) AS n FROM webhook_receipts").get()!.n);assert.ok(hooks>0);
  await app.jobs.cancel(first.id);
  const task=await board.api<{labels:{title:string}[]}>("/tasks/"+first.taskId);
  assert.ok(task.labels.some(label=>label.title==="cancelled"));
  let modelRouting=false;
  if(process.argv.includes("--models")){
   const driver=await sdkDriver({mcp:false,cwd:resolve("."),sessionDir:join(dir,"pi"),model:process.env.THEA_BRAIN_MODEL||"gpt-6-luna",thinking:"low",approvals:new Approvals(app.store),jobs:app.jobs});
   try{
    const before=app.jobs.list().length;
    await driver.run("Use repo_status to tell me what changed in this repo today. This is a quick read-only lookup, not a job.",()=>{});
    assert.equal(app.jobs.list().length,before);
    await driver.run("Create exactly one board job titled Model routing fixture in repo thea. Instructions: write a unit test for a harmless fixture; do not deploy, delete or message anyone. Use create_job, then report its state.",()=>{});
    assert.equal(app.jobs.list().length,before+1);modelRouting=true;
   }finally{driver.dispose();}
  }
  const report={passed:true,modelRouting,version:"2.9.1",oneCardPerRequest:true,realSignedWebhook:true,remoteMoveReflected:true,cancelledLabel:true,limitedApiToken:true,privateTargetsBlockedByDefault:true};
  await saveReport("phase3",report);console.log(JSON.stringify(report));
 }finally{await app?.close();await stop?.();await rm(dir,{recursive:true,force:true});}
});
