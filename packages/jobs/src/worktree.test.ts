import {test} from "node:test";import assert from "node:assert/strict";import {mkdtemp,writeFile,readFile,rm,access} from "node:fs/promises";import {tmpdir} from "node:os";import {join} from "node:path";import {execFile} from "node:child_process";import {promisify} from "node:util";import {makeWorktree} from "./worktree.js";
const exec=promisify(execFile);
test("worktrees snapshot dirty source files without committing or copying private .env",async()=>{
 const dir=await mkdtemp(join(tmpdir(),"thea-worktree-"));const repo=join(dir,"repo"),target=join(dir,"job");
 await import("node:fs/promises").then(fs=>fs.mkdir(repo));const git=(...args:string[])=>exec("git",["-c","core.hooksPath=/dev/null",...args],{cwd:repo});
 try{
  await git("init","-q");await git("config","user.name","Test");await git("config","user.email","test@example.invalid");
  await writeFile(join(repo,"readme"),"old");await git("add",".");await git("commit","-qm","seed");
  await writeFile(join(repo,"readme"),"new");await writeFile(join(repo,"draft"),"pending");await writeFile(join(repo,".env"),"PRIVATE");
  const head=(await git("rev-parse","HEAD")).stdout;
  await makeWorktree(repo,target,"thea-test");
  assert.equal(await readFile(join(target,"readme"),"utf8"),"new");assert.equal(await readFile(join(target,"draft"),"utf8"),"pending");
  await assert.rejects(access(join(target,".env")));assert.equal((await git("rev-parse","HEAD")).stdout,head);
 }finally{await rm(dir,{recursive:true,force:true});}
});
