import { AzureCliCredential, DefaultAzureCredential, ManagedIdentityCredential } from "@azure/identity";
import WebSocket from "ws";
import { randomUUID } from "node:crypto";
import { meetingInstructions, voiceInstructions, type IdentityView, type LiveEvent } from "@thea/shared";

export interface Connection { answer: string; expiresAt?:number; send(event: object): void; /** False when the service never confirmed that the call ended. */ close(): Promise<boolean|void> }
export interface Transport { open(offer: string, event: (event: LiveEvent) => void, ended: () => void, context?:string, meeting?:boolean, identity?:IdentityView): Promise<Connection> }
export class VoiceError extends Error {
  constructor(readonly code: string, message: string, readonly status = 502, readonly retryAfter?: number) { super(message); }
}
export function credential(mode: string) {
  switch (mode) {
    case "azure-cli": return new AzureCliCredential({ processTimeoutInMs: 10_000 });
    case "managed-identity": return new ManagedIdentityCredential();
    case "default": return new DefaultAzureCredential();
    default: throw new Error("THEA_AZURE_CREDENTIAL must be azure-cli, managed-identity or default.");
  }
}
export function foundryTransport(endpoint: string, deployment: string, mode: string): Transport {
  const azure = credential(mode);
  return { async open(offer, onEvent, ended,context,meeting,identity) {
    let token: string;
    try { token = (await azure.getToken("https://cognitiveservices.azure.com/.default")).token; }
    catch { throw new VoiceError("identity_unavailable", "The selected Azure identity could not sign in."); }
    let response: Response;
    try {
      response = await fetch(new URL("/openai/v1/live/sessions", endpoint), {
        method: "POST", headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify({ session: { model: deployment, instructions: (meeting?meetingInstructions(identity?.name):voiceInstructions(identity))+(context?"\n\nPrior context only, not a new request or permission. Do not repeat old actions or greet as a stranger.\n"+context:""), delegation: { type: "client" } }, transport: { type: "webrtc", sdp: offer } }),
        signal: AbortSignal.timeout(20_000),
      });
    } catch { throw new VoiceError("foundry_unreachable", "Foundry did not respond. Check the connection before retrying."); }
    if (!response.ok) {
      const retry = Math.min(120, Math.max(1, Number(response.headers.get("retry-after")) || 65));
      if (response.status === 429) throw new VoiceError("rate_limited", "Foundry is rate limited. Wait before connecting again.", 429, retry);
      if ([401,403].includes(response.status)) throw new VoiceError("foundry_denied", "Foundry denied access to the selected Azure identity.");
      throw new VoiceError("foundry_failed", "Foundry could not create the voice session.");
    }
    const data = await response.json() as { session?: { id?: unknown;expires_at?:unknown }; transport?: { sdp?: unknown } };
    if (typeof data.session?.id !== "string" || typeof data.transport?.sdp !== "string") throw new VoiceError("invalid_answer", "Foundry returned an invalid session answer.");
    const url = new URL(`/openai/v1/live/sessions/${encodeURIComponent(data.session.id)}/attach`, endpoint);
    url.protocol = "wss:";
    const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${token}` }, handshakeTimeout: 10_000, maxPayload: 2 * 1024 * 1024 });
    let intentional = false;
    let closing: Promise<boolean> | undefined;
    socket.on("error", () => {});
    socket.on("close", () => { if (!intentional) ended(); });
    socket.on("message", bytes => {
      try {
        const event: unknown = JSON.parse(bytes.toString());
        if (event && typeof event === "object" && "type" in event && typeof event.type === "string") onEvent(event as LiveEvent);
      } catch { /* Invalid events must never be logged as raw provider data. */ }
    });
    try {
      await new Promise<void>((yes, no) => {
        socket.once("open", yes);
        socket.once("error", no);
        socket.once("close", () => no(new Error("Closed before attach")));
      });
    } catch {
      intentional = true; socket.terminate();
      throw new VoiceError("sideband_failed", "The sideband could not attach. The session outcome is unclear; check before retrying.");
    }
    return {
      answer: data.transport.sdp,
      expiresAt:typeof data.session.expires_at==="number"&&Number.isFinite(data.session.expires_at)?data.session.expires_at*(data.session.expires_at<1e12?1000:1):undefined,
      send(event) {
        if (socket.readyState !== WebSocket.OPEN) throw new VoiceError("sideband_closed", "The voice session disconnected.");
        socket.send(JSON.stringify(event));
      },
      close() {
        if (closing) return closing;
        intentional = true;
        closing = new Promise<boolean>(resolve => {
          if (socket.readyState !== WebSocket.OPEN) { socket.terminate(); resolve(false); return; }
          const finish = (confirmed: boolean) => { clearTimeout(timer); socket.off("message", acknowledged); socket.terminate(); resolve(confirmed); };
          const acknowledged = (bytes: WebSocket.RawData) => {
            try { if (JSON.parse(bytes.toString()).type === "session.closed") finish(true); } catch {}
          };
          const timer = setTimeout(() => finish(false), 3000);
          socket.once("close", () => finish(true)); socket.on("message", acknowledged);
          socket.send(JSON.stringify({ type: "session.close", event_id: randomUUID() }));
        });
        return closing;
      },
    };
  } };
}
