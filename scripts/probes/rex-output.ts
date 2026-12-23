// CLI events have two wrappers; never infer agent state from terminal output.
export function rexEventSummary(value: unknown): { type: string; programState?: string } {
  type Event = { type?: string; payload?: { event?: Event; name?: string; record?: { state?: string }; payload?: { record?: { state?: string } } } };
  let event = value as Event | null;
  if (event?.type === "session_event") event = event.payload?.event ?? null;
  if (event?.type === "block_event") {
    const name = event.payload?.name || "unknown";
    const state = event.payload?.payload?.record?.state;
    return { type: "terminal." + name, programState: state && /^(idle|working|done|blocked|error)$/.test(state) ? state : undefined };
  }
  return { type: event?.type || "unknown" };
}

export function workerIds(value: unknown, ownBlock = process.env.REX_BLOCK) {
  const data = value as { session_id?: unknown; initial_windows?: { block_ids?: unknown[] }[] } | null;
  const sessionId = data?.session_id;
  const blockId = data?.initial_windows?.[0]?.block_ids?.[0];
  if (typeof sessionId !== "string" || !/^session:[a-f0-9-]{36}$/.test(sessionId) ||
      typeof blockId !== "string" || !/^block:[a-f0-9-]{36}$/.test(blockId) || blockId === ownBlock)
    throw new Error("Rex returned invalid or unsafe IDs; inspect the new session manually.");
  return { sessionId, blockId };
}
