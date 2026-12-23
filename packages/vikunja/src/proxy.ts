import {createServer} from "node:http";
export function webhookProxy(target:()=>string){
 const server=createServer((req,res)=>{void(async()=>{
  if(req.method!=="POST"||req.url!==target()){res.writeHead(403);res.end("Target not allowed");return;}
  const chunks:Buffer[]=[];let size=0;
  for await(const chunk of req){const bytes=Buffer.from(chunk);size+=bytes.length;if(size>128*1024){res.writeHead(413);res.end();return;}chunks.push(bytes);}
  const signature=req.headers["x-vikunja-signature"];
  if(typeof signature!=="string"){res.writeHead(401);res.end();return;}
  const response=await fetch(target(),{method:"POST",headers:{"Content-Type":"application/json","X-Vikunja-Signature":signature},body:Buffer.concat(chunks),signal:AbortSignal.timeout(6000)});
  await response.arrayBuffer();res.writeHead(response.status);res.end();
 })().catch(()=>{if(!res.headersSent)res.writeHead(502);res.end();});});
 server.on("connect",(_req,socket)=>socket.destroy());
 return server;
}
