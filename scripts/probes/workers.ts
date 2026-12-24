import {mkdtemp,writeFile,readFile,rm,access} from "node:fs/promises";
import {tmpdir} from "node:os";import {join,resolve} from "node:path";
import {once} from "node:events";import {execFile} from "node:child_process";import {promisify} from "node:util";
import assert from "node:assert/strict";import {setTimeout as sleep} from "node:timers/promises";
import {initializeBoard,startVikunja,Vikunja} from "@thea/vikunja";import {Rex} from "@thea/rex";
import {createApp} from "../../apps/server/src/app.js";import {main,saveReport} from "./common.js";
const exec=promisify(execFile);
main(async()=>{
 if(!process.argv.includes("--run"))throw new Error("--run starts and prompts two disposable normal interactive Pi workers in Rex, using your models.");
 const model=process.env.THEA_WORKER_MODEL||"gpt-6.1-sol";
 const dir=await mkdtemp(join(tmpdir(),"thea-workers-")),repo=join(dir,"repo");
 await import("node:fs/promises").then(fs=>fs.mkdir(repo));
 const git=(cwd:string,...args:string[])=>exec("git",["-c","core.hooksPath=/dev/null",...args],{cwd,timeout:15000});
 let app:ReturnType<typeof createApp>|undefined;let stopBoard:(()=>Promise<void>)|undefined;
 const rex=new Rex();const refs:{sessionId:string;blockId:string}[]=[];
 try{
  await git(repo,"init","-q");await git(repo,"config","user.name","Thea test");await git(repo,"config","user.email","thea-test@example.invalid");
  await writeFile(join(repo,"seed.txt"),"seed\n");await git(repo,"add","seed.txt");await git(repo,"commit","-qm","Seed fixture");
  await writeFile(join(repo,"draft.txt"),"Pre-existing uncommitted fixture\n");
  const before=(await git(repo,"status","--porcelain")).stdout;
  const config=await initializeBoard({binary:resolve(".local/tools/vikunja"),dir:join(dir,"board"),port:4376,proxyPort:4377,hookTarget:"http://127.0.0.1:4375/hooks/vikunja"});
  stopBoard=(await startVikunja(resolve(".local/tools/vikunja"),join(dir,"board"),4376)).stop;
  const settings={dbPath:join(dir,"thea.db"),board:config,repos:{fixture:repo},dispatcher:{root:join(dir,"workers"),workerExtension:resolve("pi-extensions/worker/dist/index.js"),model,thinking:"high",serverUrl:"http://127.0.0.1:4375",limit:2},transport:{async open(){throw new Error("No voice in this test");}}};
  app=createApp(settings);app.server.listen(4375,"127.0.0.1");await once(app.server,"listening");
  const jobs=[];
  for(const [name,file,question] of [["Colour worker","colour.txt","Which colour?"],["Shape worker","shape.txt","Which shape?"]])jobs.push(await app.jobs.create({title:name!,repo:"fixture",cwd:repo,useWorktree:true,prompt:`This is an isolated integration fixture. Use your normal Pi tools autonomously. Read seed.txt and draft.txt. Call report_status to say you started, then ask_ben with exactly the question '${question}' and wait. After the owner answers, write only ${file} with the answer followed by a newline. Verify it with bash. Stage ${file} and commit it with a short message. Call finish_job with the filename, test result and commit hash. Do not create subtasks, merge, push, deploy, delete or message anyone.`},name!));
  for(let i=0;i<120;i++){
   if(jobs.every(job=>app!.jobs.get(job.id).question?.text.includes("Which")))break;
   await app.dispatcher!.tick();await sleep(1000);
  }
  const runs=app.jobs.runs();
  for(const run of runs)if(run.sessionId&&run.blockId)refs.push({sessionId:run.sessionId,blockId:run.blockId});
  console.log("Worker tools:",JSON.stringify(runs.map(run=>run.tools)));
  console.log("Worker states:",JSON.stringify(jobs.map(job=>({state:app!.jobs.get(job.id).state,update:app!.jobs.get(job.id).update,question:app!.jobs.get(job.id).question?.text}))));
  assert.equal(runs.length,2);assert.ok(runs.every(run=>run.sessionId&&run.blockId));
  assert.notEqual(runs[0]!.sessionId,runs[1]!.sessionId);
  assert.ok(jobs.every(job=>app!.jobs.get(job.id).question?.text.includes("Which")),"Both autonomous workers must ask their fixture questions");
  for(const run of runs){assert.ok(run.tools?.includes("bash")&&run.tools.includes("write"),"Worker keeps normal Pi tools");assert.ok(!run.tools?.includes("create_job"),"Brain job tools must not leak into worker sessions");}
  // Stop only Thea, not Rex or Pi. Blocking ask_ben calls must survive this outage.
  await app.close();app=undefined;await sleep(2500);
  app=createApp(settings);app.server.listen(4375,"127.0.0.1");await once(app.server,"listening");await app.dispatcher!.tick();
  assert.deepEqual(app.jobs.runs().map(run=>run.sessionId).sort(),runs.map(run=>run.sessionId).sort());
  for(const [title,answer] of [["Colour worker","blue"],["Shape worker","circle"]]){const job=app.jobs.list().find(job=>job.title===title)!;await app.jobs.answer(job.id,answer!,false,job.question!.id);}
  for(let i=0;i<120&&!jobs.every(job=>app!.jobs.get(job.id).state==="done");i++){await app.dispatcher!.tick();await sleep(1000);}
  assert.ok(jobs.every(job=>app!.jobs.get(job.id).state==="done"),"Only finish_job should finish both jobs");
  const board=new Vikunja(config);await app.jobs.reconcile();
  for(const [i,[filename,answer]] of [["colour.txt","blue"],["shape.txt","circle"]].entries()){
   const job=app.jobs.get(jobs[i]!.id);assert.equal((await readFile(join(job.run!.worktree!,filename!),"utf8")).trim(),answer);
   const log=(await git(job.run!.worktree!,"log","-1","--format=%s")).stdout;assert.ok(!log.includes("Seed fixture"));
   assert.equal((await board.api<{done:boolean}>("/tasks/"+job.taskId)).done,true);
   await assert.rejects(access(join(repo,filename!)));
  }
  assert.equal((await git(repo,"status","--porcelain")).stdout,before);
  const direct=join(dir,"direct");await import("node:fs/promises").then(fs=>fs.mkdir(direct));
  const ordinary=await app.jobs.create({title:"Direct directory worker",cwd:direct,prompt:"This task directory is not a git repository. Write direct.txt containing direct followed by a newline. Verify exact bytes with bash, then call finish_job with the test result. Do not initialize git, create a worktree, commit, create subtasks or ask questions."},"direct");
  for(let i=0;i<90&&app.jobs.get(ordinary.id).state!=="done";i++){await app.dispatcher!.tick();await sleep(1000);}
  const directResult=app.jobs.get(ordinary.id);assert.equal(directResult.state,"done");
  assert.equal(directResult.run?.cwd,direct);assert.equal(directResult.run?.worktree,undefined);
  assert.equal((await readFile(join(direct,"direct.txt"),"utf8")).trim(),"direct");
  const report={passed:true,directNonGitDirectory:true,worktreeOptIn:true,model,normalInteractivePi:true,fullBuiltinTools:true,parallelWorkers:2,questionsAnswered:true,theaRestartPreservedWorkers:true,filesVerified:true,commitsVerified:true,finishJobRequired:true,sourceCheckoutUnchanged:true,worktreesRetainedUntilFixtureCleanup:true,rexServerRestartTested:false};
  await saveReport("workers",report);console.log(JSON.stringify(report));
 }finally{
  if(app){for(const run of app.jobs.runs(false))if(run.sessionId&&run.blockId&&!refs.some(ref=>ref.sessionId===run.sessionId))refs.push({sessionId:run.sessionId,blockId:run.blockId});await app.close();}
  for(const ref of refs)try{await rex.stop(ref);}catch{}
  await stopBoard?.();await rm(dir,{recursive:true,force:true});
 }
});
