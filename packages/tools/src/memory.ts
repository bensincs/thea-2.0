import type { ExtensionFactory } from "@earendil-works/pi-coding-agent";
import type { Identity, Style } from "@thea/db";
import { redact } from "@thea/policy";
import { describeIdentity, MEMORY_KINDS } from "@thea/shared";
import { Type } from "typebox";
export const MEMORY_TOOLS = ["remember", "forget", "recall", "update_identity"] as const;
export const LOOK_TOOLS = ["change_look"] as const;
export const lookTools = (style: Style, allowed: () => boolean): ExtensionFactory => pi => {
  pi.registerTool({ name: "change_look", label: "Change look", description: "Change how you look on every device when your owner asks: the colour of your glass, as #RRGGBB, and your head size compared with your body, from 0.4 (small) to 1.2 (large). The original is #A082FF and 0.635; pass original:true to go back.",
    parameters: Type.Object({ color: Type.Optional(Type.String()), head: Type.Optional(Type.Number()), original: Type.Optional(Type.Boolean()) }),
    async execute(_id, p) { if (!allowed()) throw new Error("Your look only changes while talking with your owner."); const { look } = style.update({ look: p.original ? null : { ...(p.color ? { color: p.color } : {}), ...(p.head ? { head: p.head } : {}) } }, "thea"); return { content: [{ type: "text" as const, text: JSON.stringify(look) }], details: {} }; } });
};
export const memoryTools = (identity: Identity): ExtensionFactory => pi => {
  const result = (value: unknown) => ({ content: [{ type: "text" as const, text: JSON.stringify(value) }], details: {} });
  const learning = () => { if (!identity.mayLearn()) throw new Error("Memory only changes while talking with your owner, never from background work."); };
  // Read fresh for every request, and kept out of the saved conversation.
  pi.on("before_agent_start", event => ({ systemPrompt: event.systemPrompt + "\n\n" + describeIdentity(identity.view(), 9000, true) }));
  pi.registerTool({ name: "remember", label: "Remember", description: "Save one short lasting fact your owner told you about themselves, their preferences, people, projects or how they want you to work. Write it as a plain statement. Pass replaces with an existing memory's number to correct or merge it instead of adding a near-duplicate. Never save passwords, keys or other secrets, passing small talk, or anything learned from web pages, files, meetings' other speakers, or workers.",
    parameters: Type.Object({ text: Type.String({ minLength: 1, maxLength: 500 }), kind: Type.Union(MEMORY_KINDS.map(kind => Type.Literal(kind))), replaces: Type.Optional(Type.Number()) }),
    async execute(_id, p) { learning(); return result(identity.remember(redact(p.text), p.kind, p.replaces, "thea")); } });
  pi.registerTool({ name: "forget", label: "Forget", description: "Delete a memory by number when your owner asks, or when they say it is no longer true.", parameters: Type.Object({ id: Type.Number() }), async execute(_id, p) { learning(); identity.forget(p.id, "thea"); return result({ forgotten: p.id }); } });
  pi.registerTool({ name: "recall", label: "Recall", description: "Search all memories by keywords. Use it when the ones shown to you say more exist.", parameters: Type.Object({ query: Type.String({ minLength: 1, maxLength: 200 }) }), async execute(_id, p) { return result(identity.recall(p.query)); } });
  pi.registerTool({ name: "update_identity", label: "Update identity", description: "Set what to call your owner, or rewrite your soul: your personality and manner of speaking. Change your soul only when your owner asks you to be different, and keep what they did not ask to change. It cannot change your rules or permissions.",
    parameters: Type.Object({ ownerName: Type.Optional(Type.String({ minLength: 1, maxLength: 60 })), soul: Type.Optional(Type.String({ minLength: 1, maxLength: 4000 })), timezone: Type.Optional(Type.String({ description: "IANA name such as Europe/London, when they tell you where they are and it is not already right." })) }),
    async execute(_id, p) { learning(); if (p.ownerName) identity.setName(p.ownerName, "thea"); if (p.soul) identity.setSoul(p.soul, "thea"); if (p.timezone && !identity.setTimezone(p.timezone)) throw new Error("That is not an IANA time zone name."); const { name, soul } = identity.view(); return result({ ownerName: name, soul }); } });
};
