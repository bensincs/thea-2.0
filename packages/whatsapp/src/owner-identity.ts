// Reused from the pi-whatsapp extension. Keep protocol/identity behavior intact.
import type { WAMessageKey } from "baileys";

export type ApprovalConfig = { enabled: boolean; ownerJid?: string; error?: string };

/** Never infer the owner from the legacy allowlist, last chat, display name, or an inbound alias. */
export function approvalConfig(mode = "", owner = ""): ApprovalConfig {
  if (["", "0", "false"].includes(mode.trim().toLowerCase())) return { enabled: false };
  if (!["1", "true"].includes(mode.trim().toLowerCase())) {
    return { enabled: true, error: "PI_WHATSAPP_OWNER_APPROVAL must be 0, false, 1 or true." };
  }
  if (!/^[1-9]\d{4,14}$/.test(owner.trim())) {
    return { enabled: true, error: "Approval mode requires ONE WHATSAPP_OWNER (digits with country code)." };
  }
  return { enabled: true, ownerJid: `${owner.trim()}@s.whatsapp.net` };
}

export function directJid(jid?: string | null): string | undefined {
  const match = jid?.match(/^([1-9]\d{0,19})(?::\d{1,5})?@(s\.whatsapp\.net|lid)$/);
  return match ? `${match[1]}@${match[2]}` : undefined;
}

export interface DirectIdentity {
  /** Canonical PN when known, otherwise the exact LID. Never a display name. */
  chat: string;
  sender: string;
  owner: boolean;
}

/** LID lookups must use Baileys' authenticated local mapping, not remoteJidAlt as authority. */
export async function identifyDirect(
  key: WAMessageKey,
  ownerJid: string,
  me: { id?: string; lid?: string } | undefined,
  pnForLid: (lid: string) => Promise<string | null>,
): Promise<DirectIdentity | undefined> {
  const jid = directJid(key.remoteJid);
  if (!jid || key.participant || key.participantAlt) return;
  const selfIds = [directJid(me?.id), directJid(me?.lid)].filter(Boolean);
  const self = selfIds.includes(jid);
  // Incoming traffic cannot claim to be the linked account; outgoing third-party chats aren't prompts.
  if (self ? key.fromMe !== true : key.fromMe !== false) return;
  const canonical = async (value: string): Promise<string> => {
    if (!value.endsWith("@lid")) return value;
    if (value === directJid(me?.lid) && directJid(me?.id)) return directJid(me?.id)!;
    const pn = directJid(await pnForLid(value));
    return pn?.endsWith("@s.whatsapp.net") ? pn : value;
  };
  const chat = await canonical(jid);
  const alt = directJid(key.remoteJidAlt);
  if (key.remoteJidAlt && !alt) return;
  if (alt) {
    const other = await canonical(alt);
    if (other.endsWith("@s.whatsapp.net") && chat.endsWith("@s.whatsapp.net") && other !== chat) return;
  }
  return { chat, sender: chat, owner: chat === ownerJid };
}
