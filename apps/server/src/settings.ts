import type { Store } from "@thea/db";

export class SettingError extends Error { constructor(message: string, readonly status = 400) { super(message); } }
export const SIGN_INS = ["azure-cli", "managed-identity", "default"] as const;
export const THINKING = ["off", "minimal", "low", "medium", "high", "xhigh", "max"] as const;
/** Everything that can change while Thea runs. Environment variables only supply the starting values. */
export interface Live {
  foundryEndpoint: string; voiceModel: string; azureSignIn: string; voiceIdleMinutes: number;
  brainModel: string; brainThinking: string;
  workersEnabled: boolean; workerModel: string; workerThinking: string; workerLimit: number;
  autonomyEnabled: boolean; autonomyPerHour: number;
}
export interface Appliers {
  /** Resolves when Azure would accept a call with these. Otherwise explains what is wrong. */
  checkVoice?(live: Live): Promise<void>;
  /** Restarts the brain with these, or keeps the old one and throws. */
  applyBrain?(live: Live): Promise<void>;
  apply?(live: Live): void;
  models?(): Promise<string[]>;
}
const VOICE = ["foundryEndpoint", "voiceModel", "azureSignIn"] as const, BRAIN = ["brainModel", "brainThinking"] as const;
/** Her Azure token is sent to this address, so it must really be Azure. */
export function foundryEndpoint(value: string): string {
  let url: URL; try { url = new URL(value.trim().includes("://") ? value.trim() : "https://" + value.trim()); } catch { throw new SettingError("That is not a valid Foundry address."); }
  if (url.protocol !== "https:" || url.username || url.password || url.port || !/^[a-z0-9][a-z0-9-]*\.(openai|cognitiveservices|services\.ai)\.azure\.com$/.test(url.hostname)) throw new SettingError("Use the resource's own address, like https://my-resource.openai.azure.com.");
  return url.origin;
}
export class Settings {
  private saved: Partial<Live>; private changing: Promise<unknown> = Promise.resolve(); private known?: { at: number; models: string[] };
  constructor(private store: Store, private defaults: Live, private appliers: Appliers = {}) {
    const row = store.db.prepare("SELECT value FROM settings WHERE key='live'").get(); this.saved = row ? JSON.parse(String(row.value)) : {};
  }
  values(): Live { return { ...this.defaults, ...this.saved }; }
  private async models(): Promise<string[]> {
    if (!this.appliers.models) return [];
    if (!this.known || Date.now() - this.known.at > 10 * 60_000) this.known = { at: Date.now(), models: (await this.appliers.models()).sort() };
    return this.known.models;
  }
  async view() { return { values: this.values(), changed: Object.keys(this.saved), models: await this.models().catch(() => []), thinking: THINKING, signIns: SIGN_INS }; }
  /** Null puts a setting back to its starting value. Nothing is kept unless all of it works. */
  update(input: Record<string, unknown>): Promise<void> { const next = this.changing.then(() => this.change(input), () => this.change(input)); this.changing = next.catch(() => {}); return next; }
  private async change(input: Record<string, unknown>) {
    const saved: Record<string, unknown> = { ...this.saved }, before = this.values();
    for (const [key, value] of Object.entries(input)) {
      if (!Object.hasOwn(this.defaults, key)) throw new SettingError(`There is no setting called ${key.slice(0, 40)}.`);
      if (value === null) delete saved[key]; else saved[key] = await this.valid(key as keyof Live, value);
    }
    const next = { ...this.defaults, ...saved } as Live, differs = (keys: readonly (keyof Live)[]) => keys.some(key => next[key] !== before[key]);
    if (input.workersEnabled === true && !next.workerModel) throw new SettingError("Choose a model for workers first.");
    if (differs(VOICE)) { if (!next.foundryEndpoint || !next.voiceModel) throw new SettingError("Enter both the Foundry address and the voice model."); await this.appliers.checkVoice?.(next); }
    // Last, because it is the only step that changes anything while being tried.
    if (differs(BRAIN)) await this.appliers.applyBrain?.(next);
    this.saved = saved as Partial<Live>;
    this.store.transaction(() => {
      this.store.db.prepare("INSERT INTO settings(key,value) VALUES('live',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").run(JSON.stringify(this.saved));
      this.store.decision("owner", "settings", "settings_changed", { changed: (Object.keys(next) as (keyof Live)[]).filter(key => next[key] !== before[key]) });
    });
    this.appliers.apply?.(next);
  }
  private async valid(key: keyof Live, value: unknown): Promise<unknown> {
    const text = (what: string, pattern: RegExp) => { if (typeof value !== "string" || !pattern.test(value.trim())) throw new SettingError(`Enter ${what}.`); return value.trim(); };
    const whole = (what: string, min: number, max: number) => { if (typeof value !== "number" || !Number.isInteger(value) || value < min || value > max) throw new SettingError(`${what} must be between ${min} and ${max}.`); return value; };
    const oneOf = (options: readonly string[], what: string) => { if (typeof value !== "string" || !options.includes(value)) throw new SettingError(`${what} must be one of: ${options.join(", ")}.`); return value; };
    switch (key) {
      case "foundryEndpoint": return foundryEndpoint(typeof value === "string" ? value : "");
      case "voiceModel": return text("the name of a voice deployment", /^[\w.-]{1,64}$/);
      case "azureSignIn": return oneOf(SIGN_INS, "Azure sign-in");
      case "voiceIdleMinutes": return whole("Minutes of silence", 1, 30);
      case "brainThinking": case "workerThinking": return oneOf(THINKING, "Thinking");
      case "brainModel": case "workerModel": { const id = text("a model", /^[\w.:/-]{1,80}$/), models = await this.models(); if (models.length && !models.includes(id)) throw new SettingError(`${id} is not available to this GitHub Copilot account.`); return id; }
      case "workerLimit": return whole("Workers at once", 1, 4);
      case "autonomyPerHour": return whole("Runs an hour", 1, 1000);
      case "workersEnabled": case "autonomyEnabled": if (typeof value !== "boolean") throw new SettingError("Expected on or off."); return value;
    }
  }
}
