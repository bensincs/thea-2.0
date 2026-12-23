import {test} from "node:test";
import assert from "node:assert/strict";
import {SessionManager,SettingsManager,type AgentSessionEvent} from "@earendil-works/pi-coding-agent";
import {stripTerminalSequences,type Terminal} from "@earendil-works/pi-tui";
import {brainTerminal,type BrainTerminalSession} from "./terminal.js";
import {setTimeout as sleep} from "node:timers/promises";

test("live Pi components show requests, tools and output without another session or private reasoning",async()=>{
 let receive!:(event:AgentSessionEvent)=>void,output="",unsubscribed=false,stopped=false,input!:(data:string)=>void;
 const terminal:Terminal={
  columns:100,rows:50,kittyProtocolActive:false,
  start(handler){input=handler;},stop(){stopped=true;},async drainInput(){},
  write(data){output+=data;},moveBy(){},hideCursor(){},showCursor(){},clearLine(){},clearFromCursor(){},clearScreen(){},setTitle(){},setProgress(){},setProgramStatus(){},
 };
 const session:BrainTerminalSession={
  sessionId:"existing-brain-session",settingsManager:SettingsManager.inMemory(),sessionManager:SessionManager.inMemory(process.cwd()),
  model:undefined,thinkingLevel:"low",messages:[],getToolDefinition(){return undefined;},
  subscribe(handler){receive=handler;return()=>{unsubscribed=true;};},
 };
 const stop=brainTerminal(session,terminal);
 try{
  receive({type:"message_start",message:{role:"user",content:"New conversation turns\nCurrent request: Show this request\nCurrent time: now\nINTERNAL_CONTEXT",timestamp:Date.now()}});
  receive({type:"tool_execution_start",toolCallId:"one",toolName:"bash",args:{command:"printf VISIBLE_OUTPUT"}});
  receive({type:"tool_execution_end",toolCallId:"one",toolName:"bash",isError:false,result:{content:[{type:"text",text:"VISIBLE_OUTPUT Bearer private-token"}],details:{secret:"private-details"}}});
  receive({type:"message_start",message:{role:"assistant",content:[{type:"thinking",thinking:"PRIVATE_REASONING"},{type:"text",text:"Confirmed result"}],api:"fixture",provider:"fixture",model:"fixture",stopReason:"stop",timestamp:Date.now()}} as AgentSessionEvent);
  receive({type:"tool_execution_start",toolCallId:"two",toolName:"read",args:{path:"/private/auth.json"}});
  receive({type:"tool_execution_end",toolCallId:"two",toolName:"read",isError:false,result:{content:[{type:"text",text:"PRIVATE_FILE_CONTENT"}],details:{}}});
  input("\x0f");await sleep(100);
  const text=stripTerminalSequences(output);
  for(const value of ["existing-brain-session","Show this request","bash","VISIBLE_OUTPUT","Confirmed result","Private file output hidden."])assert.ok(text.includes(value),value);
  for(const value of ["PRIVATE_REASONING","private-token","private-details","PRIVATE_FILE_CONTENT","INTERNAL_CONTEXT"])assert.ok(!text.includes(value),value);
 }finally{stop();}
 assert.ok(unsubscribed&&stopped);
});
