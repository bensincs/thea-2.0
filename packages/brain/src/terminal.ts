import {
 AssistantMessageComponent,UserMessageComponent,ToolExecutionComponent,initTheme,
 type AgentSession,type AgentSessionEvent,
} from "@earendil-works/pi-coding-agent";
import {Container,Text,TuiMainScreen,ProcessTerminal,matchesKey,stripTerminalSequences,type Terminal} from "@earendil-works/pi-tui";
import {redact} from "@thea/policy";

// This is a view of the existing session, never another agent or session writer.
// Use Pi's message and tool components; keep voice/WhatsApp as the input owners.
export type BrainTerminalSession=Pick<AgentSession,"sessionId"|"settingsManager"|"model"|"thinkingLevel"|"sessionManager"|"getToolDefinition"|"messages"|"subscribe">;
export function brainTerminal(session:BrainTerminalSession,terminal:Terminal=new ProcessTerminal(),notice:()=>string|undefined=()=>undefined){
 initTheme(session.settingsManager.getTheme(),false);
 const ui=new TuiMainScreen(terminal),chat=new Container(),status=new Text("",1,0);
 const tools=new Map<string,ToolExecutionComponent>();
 const hidden=new Set<string>();
 const privateValues=Object.entries(process.env).filter(([key,value])=>/(?:TOKEN|SECRET|PASSWORD|API_KEY|PRIVATE_KEY|CREDENTIAL)/i.test(key)&&value&&value.length>=8).map(([,value])=>value!);
 const safe=(text:string)=>{
  for(const secret of privateValues)text=text.replaceAll(secret,"[redacted]");
  return redact(stripTerminalSequences(text)).replace(/-----BEGIN [^-]*PRIVATE KEY-----[\s\S]*?-----END [^-]*PRIVATE KEY-----/g,"[redacted private key]")
   .replace(/((?:api[_-]?key|password|secret|(?:access[_-]?|refresh[_-]?)?token)["']?\s*[:=]\s*["']?)[^\s"',}]+/gi,"$1[redacted]");
 };
 const clean=<T,>(value:T):T=>JSON.parse(safe(JSON.stringify(value))) as T;
 let expanded=false,stream:AssistantMessageComponent|undefined;
 const title=new Text("Thea brain · Pi · "+session.sessionId,1,1);
 ui.addChild(title);ui.addChild(chat);ui.addChild(status);
 let shown="",extra="";
 const updateStatus=(state:string)=>{shown=state;extra=notice()||"";status.setText((extra?extra+"\n":"")+`${session.model?.id||"no model"} · ${session.thinkingLevel} · ${state}\nLive view · Ctrl+O expands tools · Ctrl+C stops Thea · use voice or WhatsApp to send requests`);};
 const watch=setInterval(()=>{if(shown&&(notice()||"")!==extra){updateStatus(shown);ui.requestRender();}},2000);watch.unref();
 const controls={render:()=>[],invalidate(){},handleInput(data:string){
  if(matchesKey(data,"ctrl+o")){expanded=!expanded;for(const component of tools.values())component.setExpanded(expanded);ui.requestRender();}
  if(matchesKey(data,"ctrl+c"))process.kill(process.pid,"SIGINT");
 }};
 ui.setFocus(controls);
 const privateArgs=(args:unknown)=>/(?:auth\.json|(?:^|[\s/"'])\.env(?:[\s."'\/]|$)|worker\.json|\.local\/(?:vikunja|workers|reports|probes|whatsapp|tailscale)\/)/i.test(JSON.stringify(args));
 const tool=(name:string,id:string,args:unknown)=>{
  if(privateArgs(args))hidden.add(id);
  const component=new ToolExecutionComponent(name,id,hidden.has(id)?{message:"Private file arguments hidden"}:clean(args),{showImages:false},session.getToolDefinition(name),ui,session.sessionManager.getCwd());
  component.setExpanded(expanded);tools.set(id,component);chat.addChild(component);return component;
 };
 const assistant=(message:Parameters<AssistantMessageComponent["updateContent"]>[0])=>clean({...message,content:message.content.filter(block=>block.type==="text")});
 const result=(id:string,value:{content?:unknown;details?:unknown},error:boolean,durationMs?:number)=>({
  content:hidden.has(id)?[{type:"text",text:"Private file output hidden."}]:Array.isArray(value.content)?value.content.filter((part):part is {type:string;text:string}=>part?.type==="text"&&typeof part.text==="string").map(part=>({type:"text",text:safe(part.text)})):[],
  isError:error,durationMs,
 });
 const userText=(content:unknown)=>{
  const raw=typeof content==="string"?content:Array.isArray(content)?content.filter(p=>p?.type==="text").map(p=>p.text).join("\n"):"";
  // Show the actual request, not the backend's large supervisor/context envelope.
  const current=raw.match(/\nCurrent request: ([\s\S]*?)\nCurrent time:/);
  return safe(current?.[1]||raw);
 };
 const accept=(event:AgentSessionEvent)=>{
  if(event.type==="agent_start")updateStatus("working");
  if(event.type==="agent_end")updateStatus("ready");
  if(event.type==="message_start"){
   if(event.message.role==="user")chat.addChild(new UserMessageComponent(userText(event.message.content)));
   if(event.message.role==="assistant"){stream=new AssistantMessageComponent(undefined,true);chat.addChild(stream);stream.updateContent(assistant(event.message),true);}
  }
  if(event.type==="message_update"&&event.message.role==="assistant")stream?.updateContent(assistant(event.message),true);
  if(event.type==="message_end"&&event.message.role==="assistant"){stream?.updateContent(assistant(event.message),false);stream=undefined;}
  if(event.type==="tool_execution_start"){
   const component=tool(event.toolName,event.toolCallId,event.args);component.setArgsComplete();component.markExecutionStarted();
  }
  if(event.type==="tool_execution_update")tools.get(event.toolCallId)?.updateResult(result(event.toolCallId,event.partialResult,false),true);
  if(event.type==="tool_execution_end")tools.get(event.toolCallId)?.updateResult(result(event.toolCallId,event.result,event.isError,event.durationMs));
  // Bound memory independently of the durable Pi transcript.
  if(chat.children.length>200){chat.children.splice(0,chat.children.length-150);const retained=new Set(chat.children);for(const[id,component]of tools)if(!retained.has(component)){tools.delete(id);hidden.delete(id);}}
  ui.requestRender();
 };
 // Restore a short window; the full session remains on disk under Pi ownership.
 for(const message of session.messages.slice(-30)){
  if(message.role==="user")chat.addChild(new UserMessageComponent(userText(message.content)));
  if(message.role==="assistant"){
   chat.addChild(new AssistantMessageComponent(assistant(message),true));
   for(const block of message.content)if(block.type==="toolCall"){const component=tool(block.name,block.id,block.arguments);component.setArgsComplete();}
  }
  if(message.role==="toolResult")tools.get(message.toolCallId)?.updateResult(result(message.toolCallId,message,message.isError));
 }
 updateStatus("ready");
 const unsubscribe=session.subscribe(accept);
 try{ui.start();}catch(error){unsubscribe();ui.stop();throw error;}
 return()=>{clearInterval(watch);unsubscribe();ui.stop();};
}
