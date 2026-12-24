import { createAgentSession, DefaultResourceLoader, getAgentDir, ModelRuntime, SessionManager, SettingsManager } from "@earendil-works/pi-coding-agent";

/** One sign-in or key that Pi has, and what it can use. Model IDs are written as provider/model. */
export interface Account { id: string; name: string; models: { id: string; name: string }[] }
interface Known { provider: string; id: string }
export const modelRef = (model: Known) => model.provider + "/" + model.id;
/** Finds a model by its full name. A bare name, as older settings have, works while there is no doubt whose it is. */
export function findModel<T extends Known>(wanted: string, available: readonly T[], usual?: string): T | undefined {
  const exact = available.find(model => modelRef(model) === wanted); if (exact) return exact;
  const same = available.filter(model => model.id === wanted); return same.length > 1 ? same.find(model => model.provider === usual) : same[0];
}
/** Everything the owner is signed in to in Pi, whichever company it is. */
export async function accounts(): Promise<Account[]> {
  const runtime = await ModelRuntime.create(), found = new Map<string, Account>();
  for (const model of await runtime.getAvailable()) {
    const account = found.get(model.provider) || { id: model.provider, name: runtime.getProvider(model.provider)?.name || model.provider, models: [] };
    account.models.push({ id: modelRef(model), name: model.name || model.id }); found.set(model.provider, account);
  }
  return [...found.values()].map(account => ({ ...account, models: account.models.sort((a, b) => a.name.localeCompare(b.name)) })).sort((a, b) => a.name.localeCompare(b.name));
}
/** The model Pi itself would start with here, or nothing when it is signed in to nothing. */
export async function usualModel(cwd: string): Promise<string | undefined> {
  const agentDir = getAgentDir(), runtime = await ModelRuntime.create(), available = await runtime.getAvailable(); if (!available.length) return undefined;
  const settings = SettingsManager.create(cwd, agentDir), provider = settings.getDefaultProvider(), id = settings.getDefaultModel(), chosen = provider && id ? findModel(provider + "/" + id, available) : undefined;
  if (chosen) return modelRef(chosen);
  const resourceLoader = new DefaultResourceLoader({ cwd, agentDir, noExtensions: true }); await resourceLoader.reload();
  const { session } = await createAgentSession({ cwd, agentDir, modelRuntime: runtime, resourceLoader, sessionManager: SessionManager.inMemory(), tools: [] });
  try { return session.model && findModel(modelRef(session.model), available) ? modelRef(session.model) : modelRef(available[0]!); } finally { session.dispose(); }
}
/** Pi's usual provider settles whose model an old bare name means. */
export const usualProvider = (cwd: string) => SettingsManager.create(cwd, getAgentDir()).getDefaultProvider();
/** Every provider Pi knows how to sign in to, those with a plain account sign-in first. */
export async function providers(): Promise<{ id: string; name: string; account: boolean }[]> {
  return (await ModelRuntime.create()).getProviders().map(({ id, name, auth }) => ({ id, name, account: !!(auth as { oauth?: unknown } | undefined)?.oauth })).sort((a, b) => Number(b.account) - Number(a.account) || a.name.localeCompare(b.name));
}
