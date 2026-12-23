import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { execFile } from "node:child_process";
import { repoStatus } from "./index.js";
const exec=promisify(execFile);
test("repo lookup reports dated commits separately from undated working-tree changes",async()=>{
 const dir=await mkdtemp(join(tmpdir(),"thea-repo-"));
 const git=(...args:string[])=>exec("git",["-c","core.hooksPath=/dev/null",...args],{cwd:dir});
 try{
  await git("init","-q");await git("config","user.email","probe@example.invalid");await git("config","user.name","Probe");
  await writeFile(join(dir,"file.txt"),"one");await git("add","file.txt");await git("commit","-qm","Initial fixture");
  await writeFile(join(dir,"file.txt"),"two");
  const today=JSON.parse(await repoStatus(dir,"today"));assert.match(today.commits,/Initial fixture/);assert.match(today.currentWorkingTree,/file.txt/);
  const recent=JSON.parse(await repoStatus(dir,"recent",undefined,new Date(Date.now()+2000)));assert.match(recent.commits,/Initial fixture/);
  const yesterday=JSON.parse(await repoStatus(dir,"yesterday"));assert.match(yesterday.commits,/No commits/);assert.match(yesterday.note,/cannot be dated/);
 }finally{await rm(dir,{recursive:true,force:true});}
});
