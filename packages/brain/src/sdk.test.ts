import {test} from "node:test";
import assert from "node:assert/strict";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createAgentSession,DefaultResourceLoader,SessionManager,SettingsManager} from "@earendil-works/pi-coding-agent";
import {BRAIN_TOOLS} from "@thea/policy";

test("SDK modifiers restore shell and file tools over a persisted read-only loadout",async()=>{
 const cwd=await mkdtemp(join(tmpdir(),"thea-loadout-"));
 const settings=SettingsManager.inMemory({defaultTools:["read","bash","edit","write"]});
 const manager=SessionManager.inMemory(cwd);
 manager.appendMessage({role:"system",content:"Legacy read-only session",timestamp:Date.now(),toolsAdded:[{name:"read",description:"Read",parameters:{type:"object",properties:{}}}]});
 const loader=new DefaultResourceLoader({cwd,agentDir:cwd,settingsManager:settings,noExtensions:true,noSkills:true,noPromptTemplates:true,noThemes:true});
 await loader.reload();
 let session:Awaited<ReturnType<typeof createAgentSession>>["session"]|undefined;
 try{
  ({session}=await createAgentSession({cwd,agentDir:cwd,settingsManager:settings,resourceLoader:loader,sessionManager:manager,tools:BRAIN_TOOLS.map(name=>"+"+name)}));
  for(const name of ["read","bash","edit","write","grep","find","ls"])assert.ok(session.getActiveToolNames().includes(name),name);
 }finally{session?.dispose();await rm(cwd,{recursive:true,force:true});}
});
