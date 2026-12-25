import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {mkdir,readFile,writeFile,rename,readdir,lstat,chmod,rm,symlink,realpath,open,copyFile} from 'node:fs/promises';
import {resolve,join,dirname} from 'node:path';
import {createHash,createPublicKey,randomUUID,verify} from 'node:crypto';
import {DatabaseSync,backup} from 'node:sqlite';
import {createServer} from 'node:net';
import {fileURLToPath,pathToFileURL} from 'node:url';
const exec=promisify(execFile),sleep=ms=>new Promise(r=>setTimeout(r,ms));
const idPattern=/^[a-f0-9-]{36}$/;
export const root=home=>join(resolve(home),'.local/releases');
export const tickets=home=>join(root(home),'requests');
export async function atomic(path,value){await mkdir(dirname(path),{recursive:true,mode:0o700});const temp=path+'.'+randomUUID()+'.tmp';await writeFile(temp,JSON.stringify(value,null,2),{mode:0o600});await rename(temp,path);}
export async function readTicket(home,id){if(!idPattern.test(id))throw Error('Invalid release ID.');return JSON.parse(await readFile(join(tickets(home),id+'.json'),'utf8'));}
export async function saveTicket(home,record){record.updated=Date.now();await atomic(join(tickets(home),record.id+'.json'),record);return record;}
export async function list(home){try{return(await Promise.all((await readdir(tickets(home))).filter(f=>/^[a-f0-9-]{36}\.json$/.test(f)).map(f=>readTicket(home,f.slice(0,-5))))).sort((a,b)=>b.created-a.created);}catch(error){if(error.code==='ENOENT')return[];throw error;}}
const protectedPath=p=>/^(supervisor\/|deploy\/|\.github\/|\.pi\/skills\/self-evolve\/|packages\/policy\/|packages\/db\/|packages\/tools\/src\/evolve\.ts$|packages\/whatsapp\/src\/(owner-identity|transport)\.ts$|apps\/server\/src\/(config|app)\.ts$|AGENTS\.md$|\.gitignore$|\.yarnrc\.yml$)/.test(p)||/(^|\/)(auth\.json|\.env(?!\.example$)[^/]*|[^/]*\.(?:pem|key))$/.test(p);
export async function git(cwd,...args){return(await exec('git',['-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false',...args],{cwd,timeout:30000,maxBuffer:4*1024*1024,env:{...process.env,GIT_TERMINAL_PROMPT:'0'}})).stdout;}
export async function fingerprint(source){
 const paths=(await git(source,'ls-files','--cached','--others','--exclude-standard','-z')).split('\0').filter(Boolean),manifest={};
 for(const path of paths){const file=join(source,path);let info;try{info=await lstat(file);}catch(e){if(e.code==='ENOENT')continue;throw e;}if(info.isSymbolicLink())throw Error('Source symlinks are not supported in automatic releases.');if(protectedPath(path))manifest[path]=createHash('sha256').update(await readFile(file)).digest('hex');}
 manifest['package.json#scripts']=JSON.stringify(JSON.parse(await readFile(join(source,'package.json'),'utf8')).scripts);
 return Object.fromEntries(Object.entries(manifest).sort(([a],[b])=>a.localeCompare(b)));
}
export async function verifyProtected(source,expected){if(JSON.stringify(await fingerprint(source))!==JSON.stringify(expected))throw Error('Protected paths or validation scripts changed. Manual release required.');}
export async function sqliteBackup(source,destination){await mkdir(dirname(destination),{recursive:true,mode:0o700});const db=new DatabaseSync(source,{readOnly:true});try{await backup(db,destination);await chmod(destination,0o600);}finally{db.close();}}
function schema(path){const db=new DatabaseSync(path,{readOnly:true});try{if(db.prepare('PRAGMA quick_check').get().quick_check!=='ok')throw Error('SQLite integrity check failed.');return JSON.stringify(db.prepare("SELECT type,name,tbl_name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type,name").all());}finally{db.close();}}
export async function artifactHash(app){
 const hash=createHash('sha256');let files=0;
 const walk=async(directory)=>{for(const entry of (await readdir(directory,{withFileTypes:true})).sort((a,b)=>a.name.localeCompare(b.name))){if(['node_modules','.git','.local'].includes(entry.name))continue;const path=join(directory,entry.name);if(entry.isDirectory())await walk(path);else if(entry.isSymbolicLink())throw Error('Artifact contains a symlink.');else if(entry.isFile()&&path.slice(app.length).split('/').includes('dist')){hash.update(path.slice(app.length));hash.update(await readFile(path));files++;}}};
 await walk(app);if(!files)throw Error('No built release artifacts.');return hash.digest('hex');
}
export async function freePort(){const server=createServer();await new Promise((yes,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',yes);});const port=server.address().port;await new Promise(yes=>server.close(yes));return port;}
export function launch(app,home,env={},stdio='inherit'){const child=spawn(process.execPath,[join(app,'apps/server/dist/index.js')],{cwd:home,env:{...process.env,THEA_HOME:home,...env},stdio});child.on('error',()=>{});return child;}
export async function stopChild(child){if(!child||!child.pid||child.exitCode!==null||child.signalCode)return;const done=new Promise(r=>child.once('exit',r));child.kill('SIGTERM');const timer=setTimeout(()=>child.kill('SIGKILL'),15000);try{await done;}finally{clearTimeout(timer);}}
export async function healthy(port,child,trial=false,releaseId,timeout=45000,expected={}){
 const end=Date.now()+timeout;
 while(Date.now()<end){if(child&&(child.exitCode!==null||child.signalCode||!child.pid))throw Error('Candidate exited before readiness.');try{const response=await fetch('http://127.0.0.1:'+port+'/health',{signal:AbortSignal.timeout(1500)});const h=await response.json();const features=(!expected.board||h.board?.configured)&&(!expected.workers||h.workers?.enabled)&&(!expected.autonomy||h.autonomy?.enabled)&&(!expected.whatsapp||h.whatsapp?.state==='connected');if(response.ok&&h.ok&&features&&(trial?h.trial===true&&h.workers.enabled===false&&h.board.configured===false&&h.whatsapp?.enabled===false:['ready','working','setup'].includes(h.brain?.state))&&(!releaseId||h.releaseId===releaseId))return h;}catch{}await sleep(150);}throw Error('Readiness timed out.');
}
export async function trial(app,home,dbPath,releaseId,options={}){
 const dir=join(root(home),'trials',releaseId);await mkdir(dir,{recursive:true,mode:0o700});const copy=join(dir,'thea.db');await sqliteBackup(dbPath,copy);const before=schema(copy),port=await freePort();
 const log=await open(join(dir,'server.log'),'a',0o600),child=launch(app,home,{THEA_TRIAL:'true',THEA_PORT:String(port),THEA_DB_PATH:copy,THEA_RELEASE_ID:releaseId,THEA_BRAIN_TERMINAL:'false',PLAYWRIGHT_BROWSERS_PATH:join(home,'.local/browsers')},['ignore',log.fd,log.fd]);
 try{await healthy(port,child,true,releaseId,options.timeout);if(schema(copy)!==before)throw Error('Trial changed the database schema. Automatic release refused.');return{passed:true,port,schemaCompatible:true};}finally{await stopChild(child);await log.close();}
}
async function check(app,home,signal){
 const log=await open(join(dirname(app),'check.log'),'a',0o600);
 try{for(const args of [['install','--immutable'],['check']])await new Promise((yes,no)=>{
  const child=spawn('npx',['--yes','@yarnpkg/cli-dist@4.19.0',...args],{cwd:app,detached:true,signal,env:{...process.env,THEA_HOME:home,PLAYWRIGHT_BROWSERS_PATH:join(home,'.local/browsers'),THEA_BRAIN_TERMINAL:'false'},stdio:['ignore',log.fd,log.fd]});
  const kill=()=>{try{process.kill(-child.pid,'SIGTERM');}catch{}};
  const timer=setTimeout(()=>{kill();no(Error('Validation timed out.'));},10*60000);
  child.once('error',error=>{clearTimeout(timer);kill();no(error);});child.once('exit',code=>{clearTimeout(timer);code===0?yes():no(Error(args[0]==='install'?'Immutable install failed.':'yarn check failed.'));});
 });}finally{await log.close();}
}
export async function prepare(home,record,options={}){
 try{
  if(!record.worktree)throw Error('Finished worker did not report a worktree.');
  if((await git(record.worktree,'status','--porcelain')).trim())throw Error('Commit all candidate changes before preparing a release.');
  const commit=(await git(record.worktree,'rev-parse','HEAD')).trim();await verifyProtected(record.worktree,record.protected);
  const app=join(root(home),'artifacts',record.id,'app');await mkdir(dirname(app),{recursive:true,mode:0o700});
  await exec('git',['-c','core.hooksPath=/dev/null','clone','--no-hardlinks','--no-checkout','--',record.worktree,app],{timeout:30000,maxBuffer:1024*1024});await git(app,'checkout','--detach',commit);await verifyProtected(app,record.protected);
  record.commit=commit;record.app=app;record.diff=(record.base?await git(app,'diff','--stat',record.base,commit):await git(app,'show','--format=short','--stat',commit)).slice(0,12000)||'Operator baseline; no source delta.';await saveTicket(home,record);
  await(options.check||check)(app,home,options.signal);
  await verifyProtected(app,record.protected);if((await git(app,'status','--porcelain')).trim())throw Error('Validation modified candidate source.');
  record.tests={passed:true,command:'yarn check'};record.trial=await(options.trial||trial)(app,home,record.dbPath,record.id);record.artifact=await artifactHash(app);record.state='ready';record.error=undefined;
 }catch(error){record.state='failed';const message=String(error.message);record.error=/^(Protected paths|Commit all|Source symlinks|No built|Trial changed|Validation modified|Readiness timed|Candidate exited|Finished worker|yarn check failed|Validation timed|Immutable install)/.test(message)?message.slice(0,400):'Release preparation failed. Inspect the private check/trial logs.';}
 return saveTicket(home,record);
}
const KEY='e/9Oy/4+MGn42yWnhdQrAc5aVy7mCniXduKBBNFHiZE=',RELEASES='https://github.com/bensincs/thea-2.0/releases';
/** What the signed release says it is. The request for it is not trusted. */
export async function signedRelease(version,from=process.env.THEA_RELEASES||RELEASES,key=process.env.THEA_UPDATE_KEY||KEY){
 if(!/^\d+\.\d+\.\d+$/.test(version))throw Error('Release refused: not a version.');
 const get=async name=>{const r=await fetch(from.replace(/\/$/,'')+'/download/v'+version+'/'+name,{signal:AbortSignal.timeout(15000)});if(!r.ok)throw Error('Release refused: it could not be downloaded.');return r.text();};
 const sums=await get('SHA256SUMS'),signature=await get('SHA256SUMS.sig'),about=await get('update.json');
 if(!verify(null,Buffer.from(sums),createPublicKey({format:'jwk',key:{kty:'OKP',crv:'Ed25519',x:Buffer.from(key,'base64').toString('base64url')}}),Buffer.from(signature.trim(),'base64'))||!sums.split('\n').includes(createHash('sha256').update(about).digest('hex')+'  update.json'))throw Error('Release refused: it is not signed.');
 const found=JSON.parse(about);if(found.version!==version||!/^[a-f0-9]{40}$/.test(found.commit))throw Error('Release refused: it is not what it says it is.');return found;
}
/** Puts a signed release together with whatever she is running, so changes she made to herself stay. */
export async function official(home,record,options={}){
 try{
  const {commit}=await(options.signed||signedRelease)(record.official),running=await realpath(join(root(home),'current')),mine=(await git(running,'rev-parse','HEAD')).trim();
  await git(home,'fetch','--no-tags',options.remote||'origin','refs/tags/v'+record.official);if((await git(home,'rev-parse','FETCH_HEAD^{commit}')).trim()!==commit)throw Error('Release refused: its tag has moved.');
  await git(home,'fetch','--no-tags',running,mine);
  const source=join(root(home),'artifacts',record.id,'source');await mkdir(dirname(source),{recursive:true,mode:0o700});await git(home,'worktree','add','-b','thea/release-'+record.id,source,mine);
  try{await git(source,'-c','user.name=Thea','-c','user.email=thea@localhost','merge','--no-edit',commit);}catch{throw Error('Release refused: changes she made to herself clash with it.');}
  // Her own changes never reach these, so what is there now must be exactly what was signed.
  const changed=(await git(source,'diff','--name-only',commit,'HEAD')).split('\n').filter(Boolean),scripts=async at=>JSON.stringify(JSON.parse(await git(source,'show',at+':package.json')).scripts);
  if(changed.some(protectedPath)||await scripts(commit)!==await scripts('HEAD'))throw Error('Release refused: protected files here differ from the release.');
  record.worktree=source;record.base=mine;record.protected=await fingerprint(source);
 }catch(error){record.state='failed';const message=String(error.message);record.error=message.startsWith('Release refused')?message:'Release refused: it could not be prepared.';return saveTicket(home,record);}
 await prepare(home,record,options);if(record.state==='ready'){record.state='approved';await saveTicket(home,record);}return record;
}
export async function switchLink(home,app){await mkdir(root(home),{recursive:true,mode:0o700});const temp=join(root(home),'current.'+randomUUID());await symlink(app,temp);await rename(temp,join(root(home),'current'));}
async function audit(home,record){await saveTicket(home,record);await writeFile(join(root(home),'history.jsonl'),JSON.stringify({id:record.id,goal:record.goal,commit:record.commit,tests:record.tests,trial:record.trial,approvedBy:record.approvedBy,reason:record.reason,outcome:record.state,time:Date.now()})+'\n',{flag:'a',mode:0o600});return record;}
export async function promote(home,record,owner,options={}){
 const prior=await realpath(join(root(home),'current'));let next,expected={};
 // A failed preflight must not interrupt the existing process.
 try{
  if(record.state!=='approved'||!record.approvedBy||!record.tests?.passed||!record.trial?.passed)throw Error();
  await verifyProtected(record.app,record.protected);if((await git(record.app,'rev-parse','HEAD')).trim()!==record.commit||(await git(record.app,'status','--porcelain')).trim()||await artifactHash(record.app)!==record.artifact)throw Error();
  const h=await healthy(record.port,owner.child,false,undefined,options.timeout);
  expected={board:!!h.board?.configured,workers:!!h.workers?.enabled,autonomy:!!h.autonomy?.enabled,whatsapp:h.whatsapp?.state==='connected'};
 }catch{record.state='failed';record.error='Release preflight failed. The running version was not interrupted.';return audit(home,record);}
 try{
  record.state='restarting';record.previous=prior;await saveTicket(home,record);
  await stopChild(owner.child);
  const snapshot=join(root(home),'backups',record.id+'.db');await sqliteBackup(record.dbPath,snapshot);record.backup=snapshot;await saveTicket(home,record);
  await switchLink(home,record.app);next=launch(record.app,home,{THEA_RELEASE_ID:record.id},options.stdio||'inherit');owner.child=next;
  await healthy(record.port,next,false,record.id,options.timeout,expected);record.state='live';record.outcome='healthy';
 }catch{
  await stopChild(next);await switchLink(home,prior);owner.child=launch(prior,home,{},options.stdio||'inherit');
  try{await healthy(record.port,owner.child,false,undefined,options.timeout,expected);record.state='rolled_back';record.outcome='previous release restored';}catch{record.state='failed';record.outcome='Rollback startup failed. Inspect the supervisor terminal.';}
  // Preserve database writes/reports received during startup; schema edits are forbidden.
  record.error='Candidate release failed; '+record.outcome+'.';
 }
 return audit(home,record);
}
export async function prune(home,dbPath){
 const db=new DatabaseSync(dbPath,{readOnly:true});try{if(Number(db.prepare('SELECT count(*) AS n FROM runs WHERE active=1').get().n))return;}finally{db.close();}
 const current=await realpath(join(root(home),'current')),records=(await list(home)).filter(r=>r.state==='live').sort((a,b)=>b.updated-a.updated),keep=new Set([current,...records.filter(r=>r.app!==current).slice(0,2).map(r=>r.app)]);
 for(const r of records)if(r.app&&!keep.has(r.app)&&r.app.startsWith(join(root(home),'artifacts')+'/')){
  // Retained job worktrees keep their branches/objects in this repository.
  // Never break them just to satisfy the normal three-release retention target.
  let worktrees;try{worktrees=await git(r.app,'worktree','list','--porcelain');}catch{continue;}
  if(worktrees.split('\n').filter(line=>line.startsWith('worktree ')).length>1)continue;
  await rm(r.app,{recursive:true,force:true});
 }
}
export async function serve(home){
 const dir=root(home);await mkdir(dir,{recursive:true,mode:0o700});const lock=await open(join(dir,'supervisor.lock'),'wx',0o600).catch(()=>{throw Error('Supervisor lock exists. Verify no supervisor is running before removing it.');});await lock.writeFile(String(process.pid));
 let stopping=false;const owner={child:undefined},abort=new AbortController();const heartbeat=setInterval(()=>{void atomic(join(dir,'heartbeat.json'),{pid:process.pid,time:Date.now()}).catch(()=>{});},1000);
 const stop=async()=>{if(stopping)return;stopping=true;abort.abort();await stopChild(owner.child);};process.once('SIGINT',()=>void stop());process.once('SIGTERM',()=>void stop());
 try{
  for(const record of await list(home)){
   if(record.state==='restarting'&&record.previous){await switchLink(home,record.previous);record.state='rolled_back';record.error='Supervisor restarted during promotion; previous release restored.';await saveTicket(home,record);}
   else if(record.state==='preparing'){record.state='failed';record.error='Preparation interrupted. Inspect retained files before requesting a new change.';await saveTicket(home,record);}
  }
  const current=await realpath(join(dir,'current')),initial=(await list(home)).find(r=>r.app===current&&['installed','live'].includes(r.state));
  owner.child=launch(current,home,initial?{THEA_RELEASE_ID:initial.id}:{});
  if(initial){await healthy(initial.port,owner.child,false,initial.id,45000);if(initial.state==='installed'){initial.state='live';initial.outcome='healthy';await audit(home,initial);}}
  while(!stopping){
   if(owner.child.exitCode!==null||owner.child.signalCode){if(owner.child.exitCode===0)break;throw Error('Thea exited. Inspect the server log.');}
   for(const record of await list(home)){
    if(stopping)break;
    if(record.state==='queued'){record.state='preparing';await saveTicket(home,record);await(record.official?official:prepare)(home,record,{signal:abort.signal});}
    if(record.state==='approved'){
     let h;try{h=await(await fetch('http://127.0.0.1:'+record.port+'/health',{signal:AbortSignal.timeout(2000)})).json();}catch{continue;}
     if(h.voice!=='off'||h.brain?.state!=='ready'||h.autonomy?.paused||h.whatsapp?.pending||h.whatsapp?.busy)continue;
     await promote(home,record,owner);if(record.state==='live'){if(record.official)await copyFile(join(record.app,'supervisor/index.mjs'),join(dir,'control/index.mjs'));await prune(home,record.dbPath);}
    }
   }
   await sleep(500);
  }
 }finally{stopping=true;clearInterval(heartbeat);await stopChild(owner.child);await lock.close();await rm(join(dir,'supervisor.lock'),{force:true});await rm(join(dir,'heartbeat.json'),{force:true});}
}
export async function install(home,id){
 try{await lstat(join(root(home),'supervisor.lock'));throw Error('Stop the supervisor before operator install.');}catch(e){if(e.code!=='ENOENT')throw e;}
 const record=await readTicket(home,id);if(record.state!=='operator_ready'||record.goal!=='Operator bootstrap'||!record.tests?.passed||!record.trial?.passed)throw Error('No tested operator baseline.');
 await verifyProtected(record.app,record.protected);if(await artifactHash(record.app)!==record.artifact||(await git(record.app,'rev-parse','HEAD')).trim()!==record.commit||(await git(record.app,'status','--porcelain')).trim())throw Error('Operator artifact changed.');
 const control=join(root(home),'control');await mkdir(control,{recursive:true,mode:0o700});await copyFile(join(record.app,'supervisor/index.mjs'),join(control,'index.mjs'));await chmod(join(control,'index.mjs'),0o600);
 record.state='installed';await audit(home,record);await switchLink(home,record.app);return record;
}
export async function bootstrap(home,stageOnly=false){
 const id=randomUUID(),source=join(root(home),'artifacts',id,'source');await mkdir(dirname(source),{recursive:true,mode:0o700});
 await git(home,'worktree','add','-b','thea/bootstrap-'+id,source,'HEAD');
 const paths=(await git(home,'ls-files','--cached','--others','--exclude-standard','-z')).split('\0').filter(Boolean);
 for(const path of paths){if(path.split('/').some(p=>['.local','.git','node_modules'].includes(p))||/(^|\/)auth\.json$/.test(path)||/(^|\/)\.env(?!\.example$)/.test(path))continue;const from=join(home,path),to=join(source,path);let info;try{info=await lstat(from);}catch(e){if(e.code==='ENOENT'){await rm(to,{force:true});continue;}throw e;}if(!info.isFile())throw Error('Bootstrap supports regular source files only.');await mkdir(dirname(to),{recursive:true});await copyFile(from,to);}
 // A file deleted and unstaged since the last commit is no longer listed above, but the checkout still has it.
 const kept=new Set(paths);for(const path of (await git(source,'ls-files','-z')).split('\0').filter(Boolean))if(!kept.has(path))await rm(join(source,path),{force:true});
 await git(source,'add','-A');await git(source,'-c','user.name=Thea','-c','user.email=thea@localhost','commit','--allow-empty','-m','Snapshot operator-built Thea baseline');
 const record={id,created:Date.now(),state:'preparing',goal:'Operator bootstrap',worktree:source,base:(await git(source,'rev-parse','HEAD')).trim(),protected:await fingerprint(source),dbPath:resolve(home,process.env.THEA_DB_PATH||'.local/thea.db'),port:Number(process.env.THEA_PORT||4310)};
 await prepare(home,record);if(record.state!=='ready')throw Error(record.error);
 record.state='operator_ready';record.approvedBy='operator';record.reason='Installed by the operator';await audit(home,record);return stageOnly?record:install(home,record.id);
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 const command=process.argv[2],home=resolve(process.argv[3]||'.');try{process.loadEnvFile(join(home,'.env'));}catch(e){if(e.code!=='ENOENT')throw e;}
 try{if(command==='run')await serve(home);else if(['bootstrap','stage','install'].includes(command)){const record=command==='install'?await install(home,process.argv[4]):await bootstrap(home,command==='stage');console.log(JSON.stringify({id:record.id,state:record.state,commit:record.commit}));}else throw Error('Use: node supervisor/index.mjs bootstrap|stage|run HOME; install HOME ID');}catch(error){console.error('Release operation failed. Inspect private release logs. '+(/^(Protected paths|yarn check failed|Readiness timed|Trial changed|Release preparation failed|Supervisor lock|Stop the supervisor)/.test(error.message)?error.message:''));process.exitCode=1;}
}
