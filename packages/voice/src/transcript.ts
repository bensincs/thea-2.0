import type { LiveEvent, Speaker, Turn } from "@thea/shared";
import type { Store } from "@thea/db";

export class Transcript {
  private active = new Map<Speaker, { key: string; text: string; timer: ReturnType<typeof setTimeout> }>();
  constructor(private store: Store, private session: string, private emit: (turn: Turn) => void, private quietMs = 750) {}
  accept(event: LiveEvent) {
    const speaker = event.type.startsWith("session.input_transcript.") ? "user"
      : event.type.startsWith("session.output_transcript.") ? "assistant" : undefined;
    if (!speaker) return;
    if (event.type.endsWith(".done")) { this.finish(speaker); return; }
    if (!event.type.endsWith(".delta") || typeof event.delta !== "string") return;
    const external = [event.item_id, event.turn_id, event.transcript_id].find(value => typeof value === "string") as string | undefined;
    let part = this.active.get(speaker);
    if (part && external && external !== part.key) { this.finish(speaker); part = undefined; }
    if (!part) {
      const key = external || this.store.newTurnKey();
      part = { key, text: this.store.getTurn(this.session + ":" + speaker + ":" + key)?.text || "", timer: setTimeout(() => {}, 0) };
      this.active.set(speaker, part);
    }
    clearTimeout(part.timer);
    part.text = (part.text + event.delta).slice(0, 32000);
    this.emit(this.store.turn(this.session, speaker, part.key, part.text, false));
    part.timer = setTimeout(() => this.finish(speaker), this.quietMs);
    part.timer.unref();
  }
  private finish(speaker: Speaker) {
    const part = this.active.get(speaker);
    if (!part) return;
    clearTimeout(part.timer); this.active.delete(speaker);
    this.emit(this.store.turn(this.session, speaker, part.key, part.text, true));
  }
  close() { this.finish("user"); this.finish("assistant"); }
}
