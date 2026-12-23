import type { ExtensionFactory } from "@earendil-works/pi-coding-agent";
import type { Board } from "@thea/shared";
import { Type } from "typebox";
export const BOARD_TOOLS = ["show_board", "clear_board"] as const;
export interface BoardPort { show(input: unknown): Board; clear(): void; current(): Board | undefined; inMeeting(): boolean; on(): boolean }
export const boardTools = (port: BoardPort): ExtensionFactory => pi => {
  const result = (value: unknown) => ({ content: [{ type: "text" as const, text: JSON.stringify(value) }], details: {} });
  const allowed = () => { if (!port.inMeeting()) throw new Error("The board only works for something your owner asks in meeting mode."); };
  // Told only in a meeting, together with what is up now, so it can be changed rather than guessed.
  pi.on("before_agent_start", event => port.inMeeting() ? { systemPrompt: event.systemPrompt + "\n\nBOARD: " + (!port.on() ? "it is switched off, so nothing can be shown. If asked to show, write up, draw or time something, say briefly that Board needs switching on in your menu first." : "during this meeting show_board can put something in your owner's camera picture. Showing now: " + JSON.stringify(port.current() ?? "nothing")) } : undefined);
  pi.registerTool({ name: "show_board", label: "Show board", description: "Show something in your owner's webcam picture during a meeting. Everyone in the meeting sees it, so show only what your owner asked for and never private notes, jobs or memories they did not name. It replaces whatever is showing: to change it, for example to tick an item, send the whole board again with the change. Keep it short, because webcam pictures are small. kinds: list (items, with done to tick), note (text), number (value, label), table (rows of cells, the first row is the heading), timer (seconds), diagram (boxes by name, arrows between them). Then reply in a few words without reading it out.",
    parameters: Type.Object({ kind: Type.Union(["list", "note", "number", "table", "timer", "diagram"].map(kind => Type.Literal(kind))), title: Type.Optional(Type.String()), items: Type.Optional(Type.Array(Type.Object({ text: Type.String(), done: Type.Optional(Type.Boolean()) }))), text: Type.Optional(Type.String()), value: Type.Optional(Type.String()), label: Type.Optional(Type.String()), rows: Type.Optional(Type.Array(Type.Array(Type.String()))), seconds: Type.Optional(Type.Number()), boxes: Type.Optional(Type.Array(Type.String())), arrows: Type.Optional(Type.Array(Type.Object({ from: Type.String(), to: Type.String() }))) }),
    async execute(_id, p) { allowed(); return result({ showing: port.show(p) }); } });
  pi.registerTool({ name: "clear_board", label: "Clear board", description: "Take down what is showing in the webcam picture.", parameters: Type.Object({}), async execute() { allowed(); port.clear(); return result({ showing: "nothing" }); } });
};
