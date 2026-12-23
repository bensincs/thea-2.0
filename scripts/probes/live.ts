import { randomUUID } from "node:crypto";

export type LiveEvent = { type: string; event_id?: string; delegation?: { id?: string }; [key: string]: unknown };

// Neither browser events nor duplicate sideband events can launch a second reply.
export function delegationHandler(send: (event: object) => void) {
  const events = new Set<string>();
  const delegations = new Set<string>();
  return (event: LiveEvent): boolean => {
    if (event.event_id) {
      if (events.has(event.event_id)) return false;
      events.add(event.event_id);
      if (events.size > 4096) events.delete(events.values().next().value!);
    }
    const id = event.delegation?.id;
    if (event.type !== "session.delegation.created" || !id || delegations.has(id)) return false;
    delegations.add(id);
    send({
      type: "session.commentary.append", event_id: randomUUID(), delegation_id: id,
      content: "The voice and backend connection work. This is the Phase zero fixed reply, not the Pi brain.",
    });
    return true;
  };
}

export class FoundrySessionError extends Error {
  constructor(readonly status: number, readonly providerCode?: string) {
    super(`Foundry session failed (HTTP ${status}${providerCode ? `, code ${providerCode}` : ""}).`);
  }
}

export async function createLiveSession(base: URL, deployment: string, token: string, offer: string, request = fetch) {
  const response = await request(new URL("/openai/v1/live/sessions", base), {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      session: {
        model: deployment,
        instructions: "You are Thea. Speak briefly. Delegate requests for facts and actions to the backend. Never claim actions succeeded without backend confirmation.",
        delegation: { type: "client" },
      },
      transport: { type: "webrtc", sdp: offer },
    }),
    signal: AbortSignal.timeout(20_000),
  });
  if (!response.ok) {
    let code: string | undefined;
    try {
      const failure = await response.json() as { error?: { code?: string } };
      if (typeof failure.error?.code === "string" && /^[A-Za-z0-9_.-]{1,80}$/.test(failure.error.code)) code = failure.error.code;
    } catch { /* Never include provider messages or raw response bodies. */ }
    throw new FoundrySessionError(response.status, code);
  }
  const data = await response.json() as { session?: { id?: string }; transport?: { sdp?: string } };
  if (!data.session?.id || !data.transport?.sdp) {
    const keys = (value: unknown) => value && typeof value === "object" ? Object.keys(value).filter(key => /^[A-Za-z0-9_]+$/.test(key)).join(",") : typeof value;
    throw new Error(`Foundry returned no session ID or SDP answer. Fields: root=${keys(data)} session=${keys(data.session)} transport=${keys(data.transport)}`);
  }
  return { id: data.session.id, sdp: data.transport.sdp };
}
