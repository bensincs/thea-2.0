import { randomUUID } from "node:crypto";
import { ModelRuntime } from "@earendil-works/pi-coding-agent";

type Runtime = Pick<ModelRuntime, "completeSimple" | "getProviders" | "getProvider" | "getAvailable" | "login" | "logout" | "listCredentials">;
type Interaction = Parameters<ModelRuntime["login"]>[2];
export type Way = "account" | "key";
/** A provider she could use, and how someone can sign in to it from an app. */
export interface Choice { id: string; name: string; ways: Way[] }
/** `removable` is false for one that comes from the server's own environment rather than a sign-in. */
export interface Signed { id: string; name: string; models: number; removable: boolean }
/** One sign-in under way, as an app shows it. Nothing secret is ever in it. */
export interface SignInView {
  id: string; provider: string; name: string; state: "working" | "waiting" | "done" | "failed"; message?: string;
  link?: { url: string; code?: string };
  ask?: { id: string; kind: "text" | "secret" | "choice" | "code"; message: string; hint?: string; options?: { id: string; label: string; about?: string }[] };
}
export class SignInError extends Error { constructor(message: string, readonly status = 400) { super(message); } }
const LIMIT = 15 * 60_000;
const web = (url: string) => { try { return ["https:", "http:"].includes(new URL(url).protocol) ? url : undefined; } catch { return undefined; } };

/** Pi keeps any key it is given, so a new one is tried with the smallest possible request. Only a clear no counts. */
export async function refused(runtime: Runtime, provider: string): Promise<boolean> {
  const models = [...await runtime.getAvailable(provider)].sort((a, b) => a.cost.input + a.cost.output - b.cost.input - b.cost.output); if (!models[0]) return false;
  const answer = await runtime.completeSimple(models[0], { messages: [{ role: "user", content: "Hi", timestamp: Date.now() }] }, { maxTokens: 16, signal: AbortSignal.timeout(20_000) }).catch(error => ({ stopReason: "error", errorMessage: String(error) }));
  return answer.stopReason === "error" && /\b40[13]\b|unauthori[sz]ed|authentication|invalid.{0,20}(key|token|credential)|incorrect.{0,20}key/i.test(answer.errorMessage || "");
}
/** Pi's sign-ins, worked from another device: one at a time, one step at a time. */
export class SignIns {
  private now?: { view: SignInView; stop: AbortController; answer?: (value: string) => void };
  /** After an account is added or removed. */
  changed: (kind: "added" | "removed", provider: string) => Promise<void> = async () => {};
  constructor(private open: () => Promise<Runtime> = () => ModelRuntime.create(), private bad = refused) {}
  view(): SignInView | undefined { return this.now?.view; }
  async list(): Promise<{ accounts: Signed[]; providers: Choice[]; signIn?: SignInView }> {
    const runtime = await this.open(), models = await runtime.getAvailable(), stored = new Set((await runtime.listCredentials()).map(item => item.providerId)), counts = new Map<string, number>();
    for (const model of models) counts.set(model.provider, (counts.get(model.provider) || 0) + 1); for (const id of stored) if (!counts.has(id)) counts.set(id, 0);
    const byName = (a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name);
    return {
      accounts: [...counts].map(([id, count]) => ({ id, name: runtime.getProvider(id)?.name || id, models: count, removable: stored.has(id) })).sort(byName),
      providers: runtime.getProviders().map(({ id, name, auth }) => ({ id, name, ways: [...(auth.oauth ? ["account" as const] : []), ...(auth.apiKey?.login ? ["key" as const] : [])] })).filter(item => item.ways.length).sort(byName),
      signIn: this.view(),
    };
  }
  async start(provider: unknown, way: unknown): Promise<SignInView> {
    const runtime = await this.open(), found = typeof provider === "string" ? runtime.getProvider(provider) : undefined; if (!found) throw new SignInError("Pi does not know that provider.");
    if (way !== "account" && way !== "key" || !(way === "account" ? found.auth.oauth : found.auth.apiKey?.login)) throw new SignInError(`${found.name} cannot be signed in to that way.`);
    this.cancel(); const stop = new AbortController(), view: SignInView = { id: randomUUID(), provider: found.id, name: found.name, state: "working" }, mine = this.now = { view, stop } as NonNullable<typeof this.now>;
    const timer = setTimeout(() => stop.abort(new Error("Nobody finished signing in, so it was stopped.")), LIMIT); timer.unref();
    const interaction: Interaction = {
      signal: stop.signal,
      prompt: async prompt => {
        // Her server is usually another machine, so a code to type elsewhere beats a page that opens there.
        if (prompt.type === "select" && way === "account") { const device = prompt.options.find(option => /device|code/i.test(option.id + " " + option.label)); if (device) return device.id; }
        const signal = prompt.signal ? AbortSignal.any([stop.signal, prompt.signal]) : stop.signal; signal.throwIfAborted(); const id = randomUUID();
        view.ask = { id, message: /GitHub Enterprise/.test(prompt.message) ? "If your company has its own GitHub, enter its address. Otherwise leave this empty." : prompt.message.replace(/:\s*$/, ""), kind: prompt.type === "select" ? "choice" : prompt.type === "secret" ? "secret" : prompt.type === "manual_code" ? "code" : "text", ...("placeholder" in prompt && prompt.placeholder ? { hint: prompt.placeholder } : {}), ...(prompt.type === "select" ? { options: prompt.options.map(option => ({ id: option.id, label: option.label, ...(option.description ? { about: option.description } : {}) })) } : {}) }; view.state = "waiting";
        try { return await new Promise<string>((yes, no) => { mine.answer = yes; signal.addEventListener("abort", () => no(signal.reason), { once: true }); }); }
        finally { if (view.ask?.id === id) { delete view.ask; mine.answer = undefined; if (view.state === "waiting") view.state = "working"; } }
      },
      notify: event => {
        if (event.type === "device_code") { const url = web(event.verificationUri); if (url) view.link = { url, code: event.userCode }; view.state = "waiting"; delete view.message; }
        else if (event.type === "auth_url") { const url = web(event.url); if (url) view.link = { url }; view.state = "waiting"; if (event.instructions) view.message = event.instructions; else delete view.message; }
        else if (event.type === "progress") { if (!/callback/i.test(event.message)) view.message = event.message; }
        else view.message = event.message;
      },
    };
    void runtime.login(found.id, way === "account" ? "oauth" : "api_key", interaction).then(async () => {
      if (this.now !== mine) return; delete view.link; view.state = "working";
      if (way === "key") { view.message = "Trying the key…"; if (await this.bad(runtime, found.id)) { await runtime.logout(found.id); view.state = "failed"; view.message = `${found.name} did not accept that key.`; return; } }
      view.message = "Getting her ready…";
      let note: string | undefined; try { await this.changed("added", found.id); } catch (error) { note = "Signed in. " + (error instanceof Error ? error.message : "Choose her model below."); }
      view.state = "done"; view.message = note;
    }, error => { delete view.link; delete view.ask; view.state = "failed"; view.message = stop.signal.aborted ? (stop.signal.reason instanceof Error && !/aborted/i.test(stop.signal.reason.message) ? stop.signal.reason.message : "Stopped.") : SignIns.plain(error); }).finally(() => clearTimeout(timer));
    // Long enough for the first step to be there in the first answer.
    for (let i = 0; i < 20 && view.state === "working"; i++) await new Promise(done => setTimeout(done, 50));
    return view;
  }
  /** Providers' own words can be long, or repeat what was typed. */
  private static plain(error: unknown) { const text = error instanceof Error ? error.message.split("\n")[0]!.replace(/\{.*$/s, "").trim() : ""; return text && text.length < 200 ? text : "That did not work. Try again."; }
  answer(id: unknown, value: unknown) {
    const now = this.now; if (!now?.view.ask || now.view.ask.id !== id || !now.answer) throw new SignInError("That question is no longer open.", 409); if (typeof value !== "string" || value.length > 8000) throw new SignInError("Expected an answer.");
    const ask = now.view.ask; if (ask.kind === "choice" && !ask.options?.some(option => option.id === value)) throw new SignInError("Choose one of the options."); if (["secret", "code"].includes(ask.kind) && !value.trim()) throw new SignInError(ask.kind === "secret" ? "Enter the key." : "Paste the code or the address.");
    now.answer(value.trim());
  }
  cancel() { const now = this.now; this.now = undefined; if (now && ["working", "waiting"].includes(now.view.state)) now.stop.abort(); }
  async remove(provider: unknown) {
    const runtime = await this.open(), stored = (await runtime.listCredentials()).some(item => item.providerId === provider); if (typeof provider !== "string" || !stored) throw new SignInError("There is no sign-in to remove. It comes from the server's own environment.");
    await runtime.logout(provider); await this.changed("removed", provider);
  }
}
