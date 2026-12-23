/** Who said what in a meeting, so only the owner's voice can make Thea act. */
export type MeetingSpeaker = "owner" | "other" | "unknown";
export interface MeetingLine { speaker: MeetingSpeaker | "thea"; text: string }
export interface MeetingRequest { text: string; speaker: MeetingSpeaker; context: MeetingLine[] }
interface Fragment { start: number; end: number; text: string }
interface Sound { from: number; to: number; owner: number; others: number }

const NAME = /\bth(?:ea|eia|ia|eya)\b/i;
const KEEP_MS = 5 * 60_000, FOLLOW_UP_MS = 20_000;
/** Estimated silence that separates two utterances. */
const PAUSE_MS = 900;

export class MeetingFloor {
  private done = -Infinity;
  private heard: Fragment[] = [];
  private sounds: Sound[] = [];
  private spoken: { at: number; text: string }[] = [];
  /**
   * Words arrive 0.5 to 1 second after they are spoken. Their arrival is used rather than
   * GPT Live's own start_ms, which was measured drifting by up to four seconds.
   */
  transcript(text: string, now = Date.now()) {
    this.heard.push({ start: now - 1000, end: now - 450, text });
    while (this.heard[0] && now - this.heard[0].end > KEEP_MS) this.heard.shift();
  }
  said(text: string, now = Date.now()) {
    const last = this.spoken.at(-1);
    if (last && now - last.at < 1500) { last.text += text; last.at = now; } else this.spoken.push({ at: now, text });
    while (this.spoken[0] && now - this.spoken[0].at > KEEP_MS) this.spoken.shift();
  }
  /** Milliseconds of sound on the owner's microphone and from everyone else, measured by their Mac. */
  sound(owner: number, others: number, duration: number, now = Date.now()) {
    this.sounds.push({ from: now - duration, to: now, owner, others });
    while (this.sounds[0] && now - this.sounds[0].to > KEEP_MS) this.sounds.shift();
  }
  /** The newest sound report, so a decision can wait for one that covers the request. */
  get reportedUntil() { return this.sounds.at(-1)?.to ?? 0; }

  private who(start: number, end: number): MeetingSpeaker {
    // Reports are cut every 400 ms or so and words arrive late, so look a little either side.
    let owner = 0, others = 0, seen = false; start -= 250; end += 250;
    for (const sound of this.sounds) {
      const overlap = Math.min(sound.to, end) - Math.max(sound.from, start);
      if (overlap <= 0) continue;
      const share = overlap / Math.max(1, sound.to - sound.from);
      seen = true; owner += sound.owner * share; others += sound.others * share;
    }
    if (!seen) return "unknown";
    // Somebody was heard, and there are only two streams. If the meeting's was silent it was the owner, however short or quiet.
    // Overlapping talk, or a meeting leaking into the owner's microphone, is never treated as the owner.
    return others < 90 || owner >= 200 && others <= owner * 0.3 ? "owner" : "other";
  }
  /** Who said everything heard between two moments. */
  speaker(from: number, to: number): MeetingSpeaker | undefined {
    const heard = this.heard.filter(part => part.end >= from - 1000 && part.start <= to); return heard.length ? this.who(heard[0]!.start, heard.at(-1)!.end) : undefined;
  }
  /** Splits speech where a sentence ends or someone pauses. */
  private sentences(): Fragment[] {
    const out: Fragment[] = [];
    for (const part of this.heard) {
      // Recognition often sends the previous sentence's punctuation with the next word.
      const [, closing = "", rest = ""] = part.text.match(/^(\s*[.?!]+)?([\s\S]*)$/) || [];
      const last = out.at(-1);
      if (last && closing) last.text += closing.trim();
      if (!rest.trim()) continue;
      if (last && !/[.?!]\s*$/.test(last.text) && part.start - last.end < PAUSE_MS) { last.text += rest; last.end = part.end; }
      else out.push({ start: part.start, end: part.end, text: rest.trimStart() });
    }
    return out;
  }
  /** Marks everything heard so far as dealt with, so it is never acted on twice. */
  handled() { this.done = this.heard.at(-1)?.end ?? this.done; }
  /** What Thea was just asked, or undefined if nobody was talking to her. */
  request(now = Date.now()): MeetingRequest | undefined {
    // Thea often says "let me check" before asking the backend, so her speaking does not mean she has answered.
    const lines = this.sentences().filter(line => line.end > this.done && line.end > now - 30_000);
    let from = lines.findLastIndex(line => NAME.test(line.text));
    // Straight after her reply, a follow-up does not need her name again.
    if (from < 0 && lines.length && now - (this.spoken.at(-1)?.at ?? -Infinity) < FOLLOW_UP_MS) from = 0;
    if (from < 0) return;
    const asked = lines.slice(from);
    const speakers = asked.map(line => this.who(line.start, line.end));
    return {
      text: asked.map(line => line.text.trim()).join(" "),
      // Judged as one piece first, so one mumbled word cannot spoil a clear request.
      speaker: speakers.every(value => value === "owner") ? "owner" : speakers.includes("other") ? "other" : "unknown",
      context: this.context(),
    };
  }
  private context(limit = 24): MeetingLine[] {
    return [
      ...this.sentences().map(line => ({ at: line.start, speaker: this.who(line.start, line.end) as MeetingLine["speaker"], text: line.text.trim() })),
      ...this.spoken.map(line => ({ at: line.at, speaker: "thea" as const, text: line.text.trim() })),
    ].sort((a, b) => a.at - b.at).slice(-limit).map(({ speaker, text }) => ({ speaker, text }));
  }
}
