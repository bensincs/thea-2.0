import { test } from "node:test";
import assert from "node:assert/strict";
import { speechChunks, settle } from "./speech.js";
import { requestMode } from "@thea/shared";
test("speech chunks are Unicode-safe and conservatively below 500 tokens",()=>{
 const text="Hello 👋 ".repeat(600);const chunks=speechChunks(text);
 assert.equal(chunks.join(""),text);assert.ok(chunks.every(chunk=>Buffer.byteLength(chunk)<=480));
});
test("corrections and explicit stops are not confused with speech interruption",()=>{
 assert.equal(requestMode("Actually, I meant yesterday"),"correct");
 assert.equal(requestMode("stop working."),"stop");
 assert.equal(requestMode("Stop speaking for a moment"),"ask");
 assert.equal(requestMode("What is a stopwatch?"),"ask");
});
test("transcript settling respects a hard maximum under continuous deltas",async()=>{
 const start=Date.now();await settle(()=>Date.now(),()=>false,20,45);assert.ok(Date.now()-start>=40);assert.ok(Date.now()-start<200);
});
