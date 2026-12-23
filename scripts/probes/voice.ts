import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import { azureCredential } from "./azure.js";
import WebSocket from "ws";
import { endpoint, listen, main, positiveInt, readBody, reply, required, saveReport } from "./common.js";
import { createLiveSession, delegationHandler, FoundrySessionError, type LiveEvent } from "./live.js";
import { SessionSlot } from "./session-slot.js";

async function closeSocket(socket: WebSocket): Promise<void> {
  if (socket.readyState !== WebSocket.OPEN) { socket.terminate(); return; }
  await new Promise<void>(resolve => {
    const done = () => {
      clearTimeout(timer);
      socket.off("message", onMessage);
      socket.off("close", done);
      if (socket.readyState === WebSocket.OPEN) socket.close();
      resolve();
    };
    const onMessage = (data: WebSocket.RawData) => {
      try { if (JSON.parse(data.toString()).type === "session.closed") done(); } catch { /* malformed event */ }
    };
    const timer = setTimeout(() => { socket.terminate(); done(); }, 3000);
    socket.once("close", done);
    socket.on("message", onMessage);
    socket.send(JSON.stringify({ type: "session.close", event_id: randomUUID() }));
  });
}

main(async () => {
  const base = endpoint(required("THEA_FOUNDRY_ENDPOINT"), "THEA_FOUNDRY_ENDPOINT", true);
  const deployment = required("THEA_LIVE_DEPLOYMENT");
  const port = positiveInt(process.env.THEA_PROBE_PORT || "4310", "THEA_PROBE_PORT");
  const credentialMode = process.env.THEA_AZURE_CREDENTIAL || "default";
  const credential = azureCredential(credentialMode);
  const nonce = randomUUID();
  const page = (await readFile(new URL("./voice.html", import.meta.url), "utf8")).replaceAll("__NONCE__", nonce);
  const slot = new SessionSlot<{ socket: WebSocket; sdp: string }>(resource => closeSocket(resource.socket));
  let accepting = true;
  let attachedEver = false;
  const counts: Record<string, number> = Object.create(null);
  let replied = 0;
  let lastFailure: { stage: string; reason: string } | undefined;

  async function connect(offer: string) {
    return slot.open(async () => {
      let stage = "entra-token";
      try {
        const access = await credential.getToken("https://cognitiveservices.azure.com/.default");
        stage = "session-create";
        const live = await createLiveSession(base, deployment, access.token, offer);
        stage = "sideband-attach";
        const url = new URL(`/openai/v1/live/sessions/${encodeURIComponent(live.id)}/attach`, base);
        url.protocol = "wss:";
        const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${access.token}` }, handshakeTimeout: 10_000 });
        const handle = delegationHandler(event => socket.send(JSON.stringify(event)));
        socket.on("error", () => { /* Never log provider payloads or credentials. */ });
        socket.on("message", data => {
          try {
            const event = JSON.parse(data.toString()) as LiveEvent;
            if (typeof event.type !== "string") return;
            counts[event.type] = (counts[event.type] || 0) + 1;
            if (handle(event)) replied++;
          } catch { /* Do not log events, audio, SDP or transcripts. */ }
        });
        try {
          await new Promise<void>((resolve, reject) => {
            socket.once("open", resolve);
            socket.once("error", () => reject(new Error("Foundry sideband attachment failed.")));
            socket.once("close", () => reject(new Error("Foundry sideband closed before attachment.")));
          });
        } catch (error) { await closeSocket(socket); throw error; }
        attachedEver = true;
        return { socket, sdp: live.sdp };
      } catch (error) {
        const reason = error instanceof FoundrySessionError ? error.message : error instanceof Error ? error.name : "UnknownError";
        lastFailure = { stage, reason };
        throw error;
      }
    });
  }

  async function report() {
    await saveReport("voice", {
      deployment, credentialMode, attachedEver, counts, replied, lastFailure,
      // Sideband attachment is evidence, not proof of working browser audio.
      note: "Counts only. Browser audio and interruption/reconnect acceptance require manual verification.",
    });
  }

  const server = createServer((req, res) => {
    void (async () => {
      if (req.headers.host !== `127.0.0.1:${port}`) { reply(res, 403, "Use the printed loopback URL."); return; }
      if (req.method === "GET" && req.url === "/") { reply(res, 200, page, "text/html; charset=utf-8"); return; }
      if (req.method !== "POST" || req.headers["x-thea-probe"] !== nonce) { reply(res, 403, "Forbidden"); return; }
      if (req.url === "/close") {
        await slot.close(); await report(); reply(res, 200, "Closed"); return;
      }
      if (req.url !== "/connect") { reply(res, 404, "Not found"); return; }
      if (!accepting || slot.busy) { reply(res, 409, "One probe session at a time. Wait for disconnect to complete."); return; }
      try {
        const offer = (await readBody(req)).toString("utf8");
        if (!offer.startsWith("v=0")) { reply(res, 400, "Expected an SDP offer."); return; }
        // Another request may have acquired the slot while this body was read.
        // SessionSlot rejects it without closing the other request's session.
        if (slot.busy) { reply(res, 409, "Another session is already active."); return; }
        const live = await connect(offer);
        try {
          await report();
          if (res.destroyed) await slot.close();
          else reply(res, 200, live.sdp, "application/sdp");
        } catch { await slot.close(); throw new Error("Could not save the voice probe report."); }
      } catch {
        if (!res.destroyed) reply(res, 502, "Voice probe failed or was cancelled. Check Entra login, endpoint, deployment and sideband support.");
      }
    })().catch(() => { if (!res.headersSent) reply(res, 500, "Probe failed."); else res.end(); });
  });
  await listen(server, port);
  console.log(`Voice probe: http://127.0.0.1:${port} — connecting uses billable Foundry audio (15-second minimum).`);
  const shutdown = async () => {
    accepting = false;
    await slot.close(); await report();
    server.close(); server.closeAllConnections();
  };
  process.once("SIGINT", () => { void shutdown(); });
  process.once("SIGTERM", () => { void shutdown(); });
});
