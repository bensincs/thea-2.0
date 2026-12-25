import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,readFile,rm,realpath} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {randomUUID} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {git,fingerprint,verifyProtected,freePort,launch,healthy,stopChild,prepare,promote,switchLink,root,prune,saveTicket,official} from './index.mjs';

async function fixture(){
 const home=await mkdtemp(join(tmpdir(),'thea-release-')),source=join(home,'source'),port=await freePort();
 await mkdir(source);await git(source,'init','-q');
 await writeFile(join(source,'.gitignore'),'node_modules/\n**/dist/\n.local/\n');
 await writeFile(join(source,'package.json'),JSON.stringify({name:'fixture',type:'module',scripts:{check:'fixture'}}));
 await mkdir(join(source,'packages/policy'),{recursive:true});await writeFile(join(source,'packages/policy/rules.ts'),'export const policy=true;');
 await writeFile(join(source,'ability.ts'),'export const ability=true;');
 await git(source,'add','-A');await git(source,'-c','user.name=Fixture','-c','user.email=fixture@localhost','commit','-qm','Baseline');
 const dbPath=join(home,'thea.db'),db=new DatabaseSync(dbPath);db.exec("CREATE TABLE runs(active INTEGER); CREATE TABLE marker(value TEXT); INSERT INTO marker VALUES('preserved');");db.close();
 const script=(crash=false)=>`import{createServer}from'node:http';const trial=process.env.THEA_TRIAL==='true';if(${crash}&&!trial&&process.env.THEA_RELEASE_ID)process.exit(42);const server=createServer((req,res)=>{res.setHeader('content-type','application/json');res.end(JSON.stringify({ok:true,trial,releaseId:process.env.THEA_RELEASE_ID,brain:{state:'ready'},voice:'off',board:{configured:false},workers:{enabled:false},whatsapp:{enabled:false}}));});server.listen(trial?Number(process.env.THEA_PORT):${port},'127.0.0.1');process.on('SIGTERM',()=>server.close());`;
 const build=async(app,crash=false)=>{await mkdir(join(app,'apps/server/dist'),{recursive:true});await writeFile(join(app,'apps/server/dist/index.js'),script(crash));};
 await build(source);
 const id=randomUUID(),record={id,created:Date.now(),state:'preparing',goal:'Fixture self-update',worktree:source,source,base:(await git(source,'rev-parse','HEAD')).trim(),protected:await fingerprint(source),dbPath,port};
 let owner={child:undefined};
 return{home,source,port,dbPath,record,build,owner,async start(){await switchLink(home,source);owner.child=launch(source,home,{},'ignore');await healthy(port,owner.child,false,undefined,3000);},async close(){await stopChild(owner.child);await rm(home,{recursive:true,force:true});}};
}
test('protected policy changes and validation-script changes are refused',async()=>{
 const f=await fixture();try{await writeFile(join(f.source,'packages/policy/rules.ts'),'export const policy=false;');await assert.rejects(verifyProtected(f.source,f.record.protected),/Protected/);
 await writeFile(join(f.source,'packages/policy/rules.ts'),'export const policy=true;');await writeFile(join(f.source,'package.json'),JSON.stringify({scripts:{check:'true'}}));await assert.rejects(verifyProtected(f.source,f.record.protected),/Protected/);
 }finally{await f.close();}
});
test('a failing independent check never reaches release readiness',async()=>{
 const f=await fixture();try{await prepare(f.home,f.record,{check:async()=>{throw Error('yarn check failed.');}});assert.equal(f.record.state,'failed');assert.equal(f.record.trial,undefined);}finally{await f.close();}
});
test('real trial process uses a copied database and a healthy release preserves state',async()=>{
 const f=await fixture();try{
 await prepare(f.home,f.record,{check:app=>f.build(app)});assert.equal(f.record.state,'ready');assert.equal(f.record.trial.schemaCompatible,true);
 await f.start();Object.assign(f.record,{state:'approved',approvedBy:'thea',reason:'Verified assigned change'});
 await promote(f.home,f.record,f.owner,{stdio:'ignore',timeout:3000});assert.equal(f.record.state,'live');assert.equal(await realpath(join(root(f.home),'current')),f.record.app);
 const db=new DatabaseSync(f.dbPath,{readOnly:true});assert.equal(db.prepare('SELECT value FROM marker').get().value,'preserved');db.close();
 assert.equal(JSON.parse((await readFile(join(root(f.home),'history.jsonl'),'utf8')).trim()).approvedBy,'thea');
 }finally{await f.close();}
});
test('a candidate that passes trial but crashes on real startup rolls back automatically',async()=>{
 const f=await fixture();try{
 await prepare(f.home,f.record,{check:app=>f.build(app,true)});assert.equal(f.record.state,'ready');await f.start();
 Object.assign(f.record,{state:'approved',approvedBy:'thea',reason:'Fixture startup failure'});
 await promote(f.home,f.record,f.owner,{stdio:'ignore',timeout:3000});assert.equal(f.record.state,'rolled_back');assert.equal(await realpath(join(root(f.home),'current')),f.source);await healthy(f.port,f.owner.child,false,undefined,3000);
 assert.ok((await readFile(f.record.backup)).length>0);
 }finally{await f.close();}
});
test('a signed release is merged with her own changes, and refused when they clash or its tag moved',async()=>{
 const f=await fixture();try{
 const commit=async(text,file='ability.ts')=>{await writeFile(join(f.source,file),text);await git(f.source,'add','-A');await git(f.source,'-c','user.name=Fixture','-c','user.email=fixture@localhost','commit','-qm',text);return(await git(f.source,'rev-parse','HEAD')).trim();};
 await git(f.home,'init','-q');const start=f.record.base,release=async(text,version,file)=>{await git(f.source,'checkout','-q',start);const made=await commit(text,file);await git(f.source,'tag','v'+version);return made;};
 const next=await release('export const policy="newer";','2.0.0','packages/policy/rules.ts'),clash=await release('theirs','3.0.0');
 await git(f.source,'checkout','-q',start);await commit('hers');await switchLink(f.home,f.source);
 const take=async(version,signed)=>{const record={id:randomUUID(),created:Date.now(),state:'preparing',goal:'Thea '+version,official:version,approvedBy:'owner',dbPath:f.dbPath,port:f.port};await official(f.home,record,{remote:f.source,signed:async()=>({commit:signed}),check:app=>f.build(app)});return record;};
 const good=await take('2.0.0',next);assert.equal(good.state,'approved',good.error);assert.equal(await readFile(join(good.app,'ability.ts'),'utf8'),'hers');assert.match(await readFile(join(good.app,'packages/policy/rules.ts'),'utf8'),/newer/);
 assert.match((await take('3.0.0',clash)).error,/clash/);assert.match((await take('2.0.0',clash)).error,/tag has moved/);
 await commit('export const policy=false;','packages/policy/rules.ts');assert.match((await take('2.0.0',next)).error,/clash|protected/);
 }finally{await f.close();}
});
test('retention never breaks a retained job worktree or deletes provenance',async()=>{
 const f=await fixture();try{
  const id=randomUUID(),app=join(root(f.home),'artifacts',id,'app');await mkdir(join(root(f.home),'artifacts',id),{recursive:true});
  await git(f.home,'clone','--no-hardlinks',f.source,app);const retained=join(f.home,'retained-worker');
  await git(app,'worktree','add','--detach',retained,'HEAD');await switchLink(f.home,f.source);
  await saveTicket(f.home,{id,app,state:'live',created:1,updated:1});
  for(let i=0;i<2;i++){const newer=randomUUID();await saveTicket(f.home,{id:newer,app:join(root(f.home),'artifacts',newer,'app'),state:'live',created:Date.now()+i});}
  await writeFile(join(root(f.home),'artifacts',id,'check.log'),'provenance');
  await prune(f.home,f.dbPath);assert.ok(await readFile(join(retained,'ability.ts'),'utf8'));assert.match(await git(retained,'rev-parse','HEAD'),/^[a-f0-9]+/);
  await git(app,'worktree','remove',retained);await prune(f.home,f.dbPath);
  await assert.rejects(readFile(join(app,'ability.ts')));assert.equal(await readFile(join(root(f.home),'artifacts',id,'check.log'),'utf8'),'provenance');
 }finally{await f.close();}
});
test('tampered build artifacts are refused without interrupting the old process',async()=>{
 const f=await fixture();try{
 await prepare(f.home,f.record,{check:app=>f.build(app)});await f.start();const before=f.owner.child;
 await writeFile(join(f.record.app,'apps/server/dist/index.js'),'process.exit(42)');
 Object.assign(f.record,{state:'approved',approvedBy:'thea',reason:'Must reject tampering'});
 await promote(f.home,f.record,f.owner,{stdio:'ignore',timeout:3000});assert.equal(f.record.state,'failed');assert.equal(f.owner.child,before);assert.equal(before.exitCode,null);
 }finally{await f.close();}
});
