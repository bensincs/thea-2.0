// UTF-8 bytes conservatively bound token count, including byte-fallback tokenizers.
// Preserve Unicode code points; never split by JavaScript UTF-16 indices.
export function speechChunks(text:string, maxBytes=480):string[]{
  const chunks:string[]=[];let chunk="";
  for(const point of text){
    if(Buffer.byteLength(chunk+point,"utf8")>maxBytes){chunks.push(chunk);chunk="";}
    chunk+=point;
  }
  if(chunk.trim())chunks.push(chunk);
  return chunks.filter(chunk=>chunk.trim().length>0);
}
export async function settle(quietSince:()=>number, closed:()=>boolean, quietMs=600, maxMs=3000){
  const start=Date.now();
  while(!closed()){
    const remaining=Math.min(maxMs-(Date.now()-start),quietMs-(Date.now()-quietSince()));
    if(remaining<=0)return;
    await new Promise(yes=>setTimeout(yes,Math.min(remaining,50)));
  }
}
