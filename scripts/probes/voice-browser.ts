import type { Browser } from "playwright";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { access, readFile } from "node:fs/promises";
import { resolve } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { main, required, saveReport } from "./common.js";

declare global {
  interface Window {
    __theaProbe: { peers: RTCPeerConnection[]; counts: Record<string, number>; replyAcknowledged: boolean; errors: number };
  }
}

main(async () => {
  if (!process.argv.includes("--run")) throw new Error("--run opens two billable Foundry sessions for the browser/reconnect test.");
  required("THEA_FOUNDRY_ENDPOINT"); required("THEA_LIVE_DEPLOYMENT");
  process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(".local/browsers");
  const { chromium } = await import("playwright");
  const wav = resolve(process.env.THEA_VOICE_INPUT_WAV || ".local/probes/voice-input.wav");
  await access(wav);
  const port = "4350";
  const server = spawn(process.execPath, ["--import", import.meta.resolve("tsx"), resolve("scripts/probes/voice.ts")], {
    env: { ...process.env, THEA_PROBE_PORT: port }, stdio: ["ignore", "pipe", "ignore"],
  });
  const stopped = once(server, "exit");
  let browser: Browser | undefined;
  const sessions: object[] = [];
  try {
    await new Promise<void>((yes, no) => {
      const timer = setTimeout(() => no(new Error("Voice server did not start.")), 10_000);
      server.once("error", error => { clearTimeout(timer); no(error); });
      server.once("exit", () => { clearTimeout(timer); no(new Error("Voice server exited before readiness.")); });
      server.stdout.on("data", bytes => { if (bytes.toString().includes("Voice probe:")) { clearTimeout(timer); yes(); } });
    });
    browser = await chromium.launch({ args: [
      "--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream",
      `--use-file-for-fake-audio-capture=${wav}`, "--autoplay-policy=no-user-gesture-required",
    ] });
    const page = await browser.newPage();
    await page.addInitScript(() => {
      window.__theaProbe = { peers: [], counts: {}, replyAcknowledged: false, errors: 0 };
      const Original = window.RTCPeerConnection;
      window.RTCPeerConnection = class extends Original {
        constructor(configuration?: RTCConfiguration) {
          super(configuration);
          window.__theaProbe.peers.push(this);
        }
        override createDataChannel(label: string, options?: RTCDataChannelInit) {
          const channel = super.createDataChannel(label, options);
          channel.addEventListener("message", message => {
            try {
              const event = JSON.parse(message.data);
              const state = window.__theaProbe;
              state.counts[event.type] = (state.counts[event.type] || 0) + 1;
              if (event.type === "error" || event.type === "session.error") state.errors++;
              // The only commentary writer is our fixed-reply backend. Do not
              // require verbatim output: GPT Live deliberately paraphrases it.
              if (event.type === "session.commentary.appended") state.replyAcknowledged = true;
            } catch { /* Not a JSON event. */ }
          });
          return channel;
        }
      };
    });
    await page.goto(`http://127.0.0.1:${port}`);
    for (let attempt = 1; attempt <= 2; attempt++) {
      await page.evaluate(() => { window.__theaProbe.counts = {}; window.__theaProbe.replyAcknowledged = false; });
      await page.getByRole("button", { name: "Connect microphone", exact: true }).click();
      const deadline = Date.now() + 30_000;
      let evidence;
      while (Date.now() < deadline) {
        evidence = await page.evaluate(async () => {
          const state = window.__theaProbe;
          const peer = state.peers.at(-1);
          const stats = peer ? [...(await peer.getStats()).values()] : [];
          const incoming = stats.find(s => s.type === "inbound-rtp" && s.kind === "audio");
          const outgoing = stats.find(s => s.type === "outbound-rtp" && s.kind === "audio");
          const audio = document.querySelector("audio")!;
          return { connection: peer?.connectionState, counts: state.counts, replyAcknowledged: state.replyAcknowledged, errors: state.errors, receivedBytes: incoming?.bytesReceived || 0, sentBytes: outgoing?.bytesSent || 0, receivedAudioEnergy: incoming?.totalAudioEnergy || 0, playbackTime: audio.currentTime, ui: document.querySelector("#state")?.textContent };
        });
        if (evidence.replyAcknowledged && (evidence.counts["session.output_transcript.delta"] || 0) > 0 && evidence.receivedAudioEnergy > 0 && evidence.sentBytes > 0) break;
        if (evidence.ui?.startsWith("Error:")) break;
        await sleep(250);
      }
      console.log("Browser evidence before disconnect:", JSON.stringify(evidence));
      let muted = false, unmuted = false;
      if (evidence?.connection === "connected") {
        await page.getByRole("button", { name: "Mute", exact: true }).click();
        muted = await page.evaluate(() => window.__theaProbe.peers.at(-1)?.getSenders().find(s => s.track?.kind === "audio")?.track?.enabled === false);
        await page.getByRole("button", { name: "Unmute", exact: true }).click();
        unmuted = await page.evaluate(() => window.__theaProbe.peers.at(-1)?.getSenders().find(s => s.track?.kind === "audio")?.track?.enabled === true);
      }
      // Dispatch the page handler even after an error has disabled the button.
      await page.locator("#end").dispatchEvent("click");
      await page.waitForFunction(() => document.querySelector("#state")?.textContent === "Off", undefined, { timeout: 6000 });
      const backend = JSON.parse(await readFile(".local/probes/voice.json", "utf8"));
      const passed = evidence?.connection === "connected" && evidence.replyAcknowledged && (evidence.counts["session.output_transcript.delta"] || 0) > 0 && evidence.receivedAudioEnergy > 0 && evidence.sentBytes > 0 && backend.replied >= attempt && muted && unmuted;
      sessions.push({ attempt, passed, ...evidence, muted, unmuted, backendDelegationsAnswered: backend.replied });
      await saveReport("voice-browser", { browser: browser.version(), sessions, passed: sessions.length === 2 && sessions.every(s => (s as { passed: boolean }).passed) });
      console.log(JSON.stringify(sessions.at(-1), null, 2));
      if (!passed) throw new Error("Foundry browser test failed; see .local/probes/voice-browser.json. No cloud configuration was changed.");
      if (attempt === 1) {
        console.log("Disconnected. Waiting 65 seconds before reconnect: the existing deployment is limited to one new session per minute.");
        await sleep(65_000);
      }
    }
    console.log("PASS: browser offer, Entra backend, sideband delegation, non-silent returned audio, mute and reconnect without page reload.");
  } finally {
    await browser?.close();
    server.kill("SIGTERM");
    const force = setTimeout(() => server.kill("SIGKILL"), 5000);
    await stopped;
    clearTimeout(force);
  }
});
