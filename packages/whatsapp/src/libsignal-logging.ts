import {createRequire} from "node:module";

// The original extension needed a source hook for libsignal 6.0.0, whose logs dumped
// session keys. The installed 6.0.1 fixes that upstream. Require the fixed
// version; do not patch cryptographic code. Silence its known lifecycle lines
// so ordinary console output cannot corrupt the brain's terminal renderer.
const require=createRequire(import.meta.url);
const baileysRequire=createRequire(require.resolve("baileys"));
if(baileysRequire("libsignal/package.json").version!=="6.0.1")throw new Error("Unreviewed WhatsApp logging dependency version.");
const marker=Symbol.for("thea.whatsapp.lifecycle-logging");
if(!Reflect.get(console,marker)){
 const quiet=new Set(["Session already closed","Closing session","Session already open","Opening session","Removing old closed session","Closing open session in favor of incoming prekey bundle"]);
 for(const method of ["info","warn"] as const){
  const original=console[method].bind(console);
  console[method]=(...args:unknown[])=>{if(typeof args[0]==="string"&&quiet.has(args[0]))return;original(...args);};
 }
 Reflect.set(console,marker,true);
}
