import type { ExtensionFactory } from "@earendil-works/pi-coding-agent";
import type { Schedules } from "@thea/schedule";
import { Type } from "typebox";
export const SCHEDULE_TOOLS = ["set_reminder", "list_reminders", "cancel_reminder"] as const;
/** `from` is the WhatsApp chat asking now, if any, so each person's reminders go back to them. */
export const scheduleTools = (schedules: Schedules, from: () => string | undefined): ExtensionFactory => pi => {
  const result = (value: unknown) => ({ content: [{ type: "text" as const, text: JSON.stringify(value) }], details: {} });
  const allowed = () => { if (!schedules.mayChange()) throw new Error("Reminders only change while talking with someone, never from background work."); };
  pi.registerTool({ name: "set_reminder", label: "Set reminder", description: "Remind your owner at a time, once or repeatedly. It is said aloud if a call is open and otherwise sent on WhatsApp; you do not choose. Use this for every reminder: never a shell timer, cron job or worker. Give exactly one of at, inMinutes or cron, all in your owner's local time. Write text as the reminder itself, addressed to them, for example \"Call the dentist\". Set task:true only when something must be worked out or done at that time, such as a morning summary; then text is the full instruction to yourself. To change a reminder, cancel it and set a new one. Confirm with the returned when.",
    parameters: Type.Object({ text: Type.String({ minLength: 1, maxLength: 1000 }), at: Type.Optional(Type.String({ description: "Local date and time without an offset: 2027-01-31T17:00" })), inMinutes: Type.Optional(Type.Number({ minimum: 1 })), cron: Type.Optional(Type.String({ description: "Five fields in local time: 0 8 * * 1-5 is 8:00 on weekdays" })), task: Type.Optional(Type.Boolean()) }),
    async execute(_id, p) { allowed(); const to = from(); return result(schedules.add({ ...p, ...(to ? { to } : {}) })); } });
  pi.registerTool({ name: "list_reminders", label: "List reminders", description: "Read upcoming reminders and scheduled tasks with their numbers and next times.", parameters: Type.Object({}), async execute() { return result(schedules.list()); } });
  pi.registerTool({ name: "cancel_reminder", label: "Cancel reminder", description: "Cancel a reminder or scheduled task by number, including all its repeats.", parameters: Type.Object({ id: Type.Number() }), async execute(_id, p) { allowed(); schedules.cancel(p.id); return result({ cancelled: p.id }); } });
};
