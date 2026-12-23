import { redact } from "@thea/policy";
import type { Board } from "@thea/shared";
export class BoardError extends Error { status = 400; }
const words = (value: unknown, max: number, what: string): string => { const text = typeof value === "string" ? redact(value.replace(/\s+/g, " ").trim()) : ""; if (!text) throw new BoardError(`${what} is missing.`); if (text.length > max) throw new BoardError(`${what} is too long for a webcam picture: at most ${max} characters.`); return text; };
const list = (value: unknown, max: number, what: string): unknown[] => { if (!Array.isArray(value) || !value.length) throw new BoardError(`${what} are missing.`); if (value.length > max) throw new BoardError(`Too many ${what.toLowerCase()} to read on a webcam: at most ${max}.`); return value; };
const object = (value: unknown): Record<string, unknown> => { if (!value || typeof value !== "object" || Array.isArray(value)) throw new BoardError("That is not a valid board."); return value as Record<string, unknown>; };
/** Everything shown is checked and kept short here, so the app only ever draws something readable. */
export function board(input: unknown, now = Date.now()): Board {
  const data = object(input), title = data.title === undefined || data.title === "" ? {} : { title: words(data.title, 48, "The title") };
  switch (data.kind) {
    case "list": return { kind: "list", ...title, items: list(data.items, 8, "Items").map(item => { const { text, done } = object(typeof item === "string" ? { text: item } : item); return { text: words(text, 70, "An item"), ...(done === true ? { done: true } : {}) }; }) };
    case "note": return { kind: "note", ...title, text: words(data.text, 280, "The note") };
    case "number": return { kind: "number", ...title, value: words(typeof data.value === "number" ? String(data.value) : data.value, 12, "The number"), ...(data.label ? { label: words(data.label, 60, "The label") } : {}) };
    case "table": { const rows = list(data.rows, 6, "Rows").map(row => list(row, 4, "Columns").map(cell => typeof cell === "string" && !cell.trim() ? "" : words(typeof cell === "number" ? String(cell) : cell, 24, "A cell"))); if (rows.some(row => row.length !== rows[0]!.length)) throw new BoardError("Every row needs the same number of columns."); return { kind: "table", ...title, rows }; }
    case "timer": { const seconds = data.seconds; if (typeof seconds !== "number" || !(seconds >= 5 && seconds <= 4 * 3600)) throw new BoardError("A timer runs from 5 seconds to 4 hours."); return { kind: "timer", ...title, ends: Math.round(now + seconds * 1000) }; }
    case "diagram": {
      const boxes = list(data.boxes, 8, "Boxes").map(box => words(box, 24, "A box")); if (new Set(boxes).size !== boxes.length) throw new BoardError("Give every box a different name.");
      const arrows = data.arrows === undefined ? [] : (Array.isArray(data.arrows) ? data.arrows : []).slice(0, 12).map(arrow => { const { from, to } = object(arrow), a = boxes.indexOf(String(from).trim()), b = boxes.indexOf(String(to).trim()); if (a < 0 || b < 0 || a === b) throw new BoardError("Arrows must join two different boxes, using their exact names."); return { from: a, to: b }; });
      return { kind: "diagram", ...title, boxes, arrows };
    }
    default: throw new BoardError("Choose list, note, number, table, timer or diagram.");
  }
}
