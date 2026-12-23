import {execFile} from "node:child_process";import {promisify} from "node:util";
import {mkdir,lstat,copyFile,readlink,symlink,unlink,realpath} from "node:fs/promises";
import {resolve,relative,dirname,join,isAbsolute} from "node:path";
const exec=promisify(execFile);
const excluded=(path:string)=>path.split("/").some(part=>[".git","node_modules",".local"].includes(part)||part==="auth.json"||part.startsWith(".env")&&part!==".env.example");
export async function makeWorktree(repo:string,target:string,branch:string,previous?:{worktree?:string;branch?:string}){
 const source=await realpath(previous?.worktree||repo);const root=await realpath(repo);
 const git=(...args:string[])=>exec("git",["--no-optional-locks","-c","core.hooksPath=/dev/null","-c","core.fsmonitor=false",...args],{cwd:root,timeout:30000,maxBuffer:2*1024*1024});
 await mkdir(dirname(target),{recursive:true,mode:0o700});
 await git("worktree","add","-b",branch,target,previous?.branch||"HEAD");
 // Snapshot the user's non-ignored dirty checkout without committing or editing it.
 const files=(await exec("git",["-c","core.fsmonitor=false","ls-files","--cached","--others","--exclude-standard","-z"],{cwd:source,maxBuffer:4*1024*1024})).stdout.split("\0").filter(Boolean);
 for(const file of files){
  if(isAbsolute(file)||file.split("/").includes("..")||excluded(file))continue;
  const from=join(source,file),to=join(target,file);
  // Do not follow a checkout symlink while copying another file through it.
  let parent=target;for(const part of file.split("/").slice(0,-1)){parent=join(parent,part);try{if((await lstat(parent)).isSymbolicLink())throw new Error("Snapshot destination contains a symlink.");}catch(error){if((error as NodeJS.ErrnoException).code!=="ENOENT")throw error;}}
  let info;try{info=await lstat(from);}catch(error){if((error as NodeJS.ErrnoException).code==="ENOENT"){try{await unlink(to);}catch{}continue;}throw error;}
  const resolved=await realpath(dirname(from));if(relative(source,resolved).startsWith(".."))throw new Error("Snapshot source escapes the repository.");
  await mkdir(dirname(to),{recursive:true});
  try{if((await lstat(to)).isSymbolicLink())await unlink(to);}catch(error){if((error as NodeJS.ErrnoException).code!=="ENOENT")throw error;}
  if(info.isSymbolicLink()){try{await unlink(to);}catch{}await symlink(await readlink(from),to);}
  else if(info.isFile())await copyFile(from,to);
 }
}
