import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (error: Error) => void;
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}
function media() {
  const track = { enabled: true, stopped: false, stop() { this.stopped = true; } };
  return { track, getTracks: () => [track], getAudioTracks: () => [track] };
}
type Element = {
  disabled: boolean; textContent: string; srcObject?: unknown;
  onclick?: () => Promise<void> | void; play: () => Promise<void>;
};
async function page(getUserMedia: () => Promise<ReturnType<typeof media>>, close = async () => {}) {
  const elements: Record<string, Element> = {};
  for (const id of ["connect", "mute", "end", "state", "audio", "events"])
    elements["#" + id] = { disabled: false, textContent: "", play: async () => {} };
  const requests: string[] = [];
  const channel: { onmessage?: (event: { data: string }) => void; close: () => void } = { close() {} };
  let peers = 0;
  class Peer {
    iceGatheringState = "complete";
    localDescription: unknown;
    onconnectionstatechange: (() => void) | null = null;
    constructor() { peers++; }
    addTrack() {}
    createDataChannel() { return channel; }
    async createOffer() { return { type: "offer", sdp: "v=0" }; }
    async setLocalDescription(value: unknown) { this.localDescription = value; }
    async setRemoteDescription() {}
    close() { this.onconnectionstatechange?.(); }
  }
  const html = await readFile(new URL("./voice.html", import.meta.url), "utf8");
  const source = html.match(/<script type="module">([\s\S]*?)<\/script>/)?.[1];
  assert.ok(source);
  runInNewContext(source, {
    document: { querySelector: (id: string) => elements[id] },
    navigator: { mediaDevices: { getUserMedia } },
    RTCPeerConnection: Peer,
    AbortController, setTimeout, clearTimeout,
    addEventListener() {},
    fetch: async (path: string) => {
      requests.push(path);
      if (path === "/close") await close();
      return new Response("v=0");
    },
  });
  const click = async (id: string) => { await elements["#" + id]!.onclick?.(); };
  return { elements, requests, channel, click, peers: () => peers };
}
const flush = () => new Promise(resolve => setImmediate(resolve));

test("voice page connects, mutes and displays delegations without executing them", async () => {
  const stream = media();
  const ui = await page(async () => stream);
  await ui.click("connect");
  assert.equal(ui.elements["#state"]!.textContent, "Listening");
  await ui.click("mute");
  assert.equal(stream.track.enabled, false);
  await ui.click("mute");
  assert.equal(stream.track.enabled, true);
  ui.channel.onmessage?.({ data: JSON.stringify({ type: "session.delegation.created", delegation: { id: "d1" } }) });
  assert.deepEqual(ui.requests, ["/connect"]);
  await ui.click("end"); await flush();
  assert.equal(stream.track.stopped, true);
  assert.deepEqual(ui.requests, ["/connect", "/close"]);
  assert.equal(ui.elements["#state"]!.textContent, "Off");
});
test("disconnect before mic permission resolves stops late media without opening a peer", async () => {
  const permission = deferred<ReturnType<typeof media>>();
  const ui = await page(() => permission.promise);
  const connect = ui.click("connect");
  await ui.click("end"); await flush();
  const stream = media();
  permission.resolve(stream);
  await connect;
  assert.equal(stream.track.stopped, true);
  assert.equal(ui.peers(), 0);
  assert.equal(ui.elements["#state"]!.textContent, "Off");
});
test("reconnect waits for server close and stale mic failure cannot close the next attempt", async () => {
  const first = deferred<ReturnType<typeof media>>();
  const second = deferred<ReturnType<typeof media>>();
  const closed = deferred<void>();
  let attempts = 0;
  const ui = await page(() => ++attempts === 1 ? first.promise : second.promise, () => closed.promise);
  const old = ui.click("connect");
  await ui.click("end");
  assert.equal(ui.elements["#connect"]!.disabled, true);
  await ui.click("connect");
  assert.equal(attempts, 1);
  closed.resolve(); await flush();
  const next = ui.click("connect");
  assert.equal(attempts, 2);
  first.reject(new Error("Late old permission failure")); await old;
  assert.equal(ui.elements["#state"]!.textContent, "Connecting");
  assert.deepEqual(ui.requests, ["/close"]);
  await ui.click("end"); await flush();
  const stream = media(); second.resolve(stream); await next;
  assert.equal(stream.track.stopped, true);
});
test("mic denial leaves controls ready for another attempt", async () => {
  const ui = await page(async () => { throw new Error("Microphone denied"); });
  await ui.click("connect");
  assert.equal(ui.elements["#state"]!.textContent, "Error: Microphone denied");
  assert.equal(ui.elements["#connect"]!.disabled, false);
  assert.equal(ui.elements["#mute"]!.disabled, true);
});
