import {mkdtemp,mkdir,writeFile,readFile,rm,access} from "node:fs/promises";
import {join,resolve} from "node:path";import {tmpdir} from "node:os";import {once} from "node:events";
import {execFile} from "node:child_process";import {promisify} from "node:util";import {setTimeout as sleep} from "node:timers/promises";
import assert from "node:assert/strict";import {Brain,sdkDriver} from "@thea/brain";import {Rex} from "@thea/rex";
import {initializeBoard,startVikunja} from "@thea/vikunja";import {createApp} from "../../apps/server/src/app.js";import {main,saveReport} from "./common.js";
const exec=promisify(execFile);
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run uses real Copilot sessions: an autonomous orchestrator and one disposable interactive Rex worker. No Foundry audio or cloud resources.");
 const dir=await mkdtemp(join(tmpdir(),"thea-orchestrator-")),repo=join(dir,"repo");await mkdir(repo);
 const git=(cwd:string,...args:string[])=>exec("git",["-c","core.hooksPath=/dev/null",...args],{cwd,timeout:15000});
 let app:ReturnType<typeof createApp>|undefined;let stopBoard:(()=>Promise<void>)|undefined;const rex=new Rex();const tools:string[]=[];
 const refs:{sessionId:string;blockId:string}[]=[];
 try{
  await git(repo,"init","-q");await git(repo,"config","user.name","Thea test");await git(repo,"config","user.email","thea-test@example.invalid");
  await writeFile(join(repo,"README"),"Disposable orchestrator fixture\n");await git(repo,"add","README");await git(repo,"commit","-qm","Seed fixture");
  const config=await initializeBoard({binary:resolve(".local/tools/vikunja"),dir:join(dir,"board"),port:4386,proxyPort:4387,hookTarget:"http://127.0.0.1:4385/hooks/vikunja"});
  stopBoard=(await startVikunja(resolve(".local/tools/vikunja"),join(dir,"board"),4386)).stop;
  const model=process.env.THEA_BRAIN_MODEL||"gpt-6-luna",worker=process.env.THEA_WORKER_MODEL||"gpt-6.1-sol";
  app=createApp({dbPath:join(dir,"thea.db"),board:config,repos:{fixture:repo},autonomy:{enabled:true,intervalMs:500,pollMs:200,maxRunsPerHour:120},
   dispatcher:{root:join(dir,"workers"),workerExtension:resolve("pi-extensions/worker/dist/index.js"),model:worker,thinking:"high",serverUrl:"http://127.0.0.1:4385",limit:2},
   brainFactory:(approvals,changed,jobs)=>new Brain(model,"low",()=>sdkDriver({cwd:repo,sessionDir:join(dir,"brain"),model,thinking:"low",approvals,jobs,mcp:false,onTool:name=>tools.push(name)}),changed,45000,()=>JSON.stringify({repositories:["fixture"],jobs:jobs?.list()})),
   transport:{async open(){throw new Error("No voice in the supervisor test");}},
  });
  app.server.listen(4385,"127.0.0.1");await once(app.server,"listening");
  const job=await app.jobs.create({title:"Unattended orchestrator fixture",repo:"fixture",cwd:repo,useWorktree:true,requiresApproval:true,prompt:
   "Your owner's delegated acceptance goal: produce colour.txt containing blue followed by a newline and commit it on this job branch. WORKER: first call report_status, then call ask_thea with 'Which colour should I write?' and wait for her answer, even though the required colour is blue. Then write colour.txt, verify exact contents using bash, commit colour.txt, and call finish_job with the commit hash. Do not write any files outside the assigned worktree. Do not merge, push, deploy, delete or message anyone. ORCHESTRATOR FOLLOW-THROUGH: Thea is authorized to approve this fixture without asking the owner. Answer the worker blue. When the job is done, personally verify colour.txt in the reported worktree with bash, then use your own write tool to create orchestrator-verified.txt in your own repository cwd with exactly blue and a newline as a verification receipt. Do not delegate that final verification or create another job. This is a disposable local fixture; no human response is needed."},"orchestrator-fixture");
  let done=false;
  for(let i=0;i<180;i++){
   await app.dispatcher!.tick();await app.supervisor!.tick();
   const current=app.jobs.get(job.id);
   try{if(current.state==="done"&&(await readFile(join(repo,"orchestrator-verified.txt"),"utf8")).trim()==="blue"){done=true;break;}}catch{}
   await sleep(500);
  }
  console.log("Orchestrator fixture state:",JSON.stringify({job:app.jobs.get(job.id).state,question:app.jobs.get(job.id).question?.text,tools,health:app.supervisor!.health()}));
  if(!done)console.log("Orchestrator decisions:",JSON.stringify(app.store.db.prepare("SELECT state,response FROM autonomy_runs ORDER BY started DESC LIMIT 5").all()));
  assert.ok(done,"Thea must approve, answer and verify the job with no user input");
  await app.supervisor!.tick();
  const result=app.jobs.get(job.id);assert.match(result.question?.answer||"",/\bblue\b/i);
  assert.equal((await readFile(join(result.run!.worktree!,"colour.txt"),"utf8")).trim(),"blue");
  assert.ok(tools.includes("approve_job")&&tools.includes("answer_job")&&tools.includes("write")&&tools.includes("bash"));
  assert.equal(app.store.db.prepare("SELECT actor FROM decisions WHERE entity=? AND action='approve_job' ORDER BY rowid DESC LIMIT 1").get(job.id)?.actor,"thea");
  await assert.rejects(access(join(repo,"colour.txt")));
  const commit=(await git(result.run!.worktree!,"log","-1","--format=%s")).stdout;assert.ok(!commit.includes("Seed fixture"));
  const report={passed:true,model,worker,fullBrainTools:true,unattendedApproval:true,unattendedAnswer:true,workerCommitted:true,completionWokeThea:true,theaVerifiedWithBash:true,theaWroteVerificationReceipt:true,noHumanResponses:true,tools,eventRuns:Number(app.store.db.prepare("SELECT count(*) AS n FROM autonomy_runs WHERE state='done'").get()!.n)};
  await saveReport("orchestrator",report);console.log(JSON.stringify(report));
 }finally{
  if(app){for(const run of app.jobs.runs(false))if(run.sessionId&&run.blockId)refs.push({sessionId:run.sessionId,blockId:run.blockId});await app.close();}
  for(const ref of refs)try{await rex.stop(ref);}catch{}
  await stopBoard?.();await rm(dir,{recursive:true,force:true});
 }
});
