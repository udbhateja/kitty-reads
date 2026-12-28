import { BadReply } from "../_shared/sarvam.ts";
import type { Entry } from "./prompt.ts";

export type Chapter = { id: number; name: string };

/** The words of a title, to check a name against: letters and digits, in lower case. */
export function words(text: string): string[] {
  return text.toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? [];
}

/**
 * The chapters, if the AI's reply is usable: each id is an entry's, in book order, and each
 * name uses only words of its own entry's title. The app checks the same again.
 */
export function checkedChapters(value: unknown, entries: Entry[]): Chapter[] {
  if (!Array.isArray(value) || value.length === 0) throw new BadReply("chapters must be a list with at least one chapter");
  const byId = new Map(entries.map((e) => [e.id, e]));
  const chapters: Chapter[] = [];
  let last = -1;
  for (const [index, item] of value.entries()) {
    const { id, name } = (item ?? {}) as Record<string, unknown>;
    const entry = typeof id === "number" ? byId.get(id) : undefined;
    if (!entry) throw new BadReply(`chapter ${index + 1}: id ${id} is not in the contents`);
    if (entry.id <= last) throw new BadReply(`chapter ${index + 1}: ids must go up in book order`);
    last = entry.id;
    if (typeof name !== "string") throw new BadReply(`chapter ${index + 1}: name must be text`);
    const title = new Set(words(entry.title));
    const stray = words(name).filter((w) => !title.has(w));
    if (stray.length) throw new BadReply(`chapter ${index + 1}: "${stray[0]}" is not in the title of entry ${entry.id}`);
    chapters.push({ id: entry.id, name: name.trim() });
  }
  return chapters;
}
