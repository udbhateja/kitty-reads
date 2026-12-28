// POST /functions/v1/find-chapters
// Ticket 3.7: picks a book's chapters from its table of contents, when the app's own rules aren't sure.
//
// In:  { book: "gutenberg-1342" | null, title?: string, entries: [{ id, title, level, file, words, at }],
//        printed?: string }
//      The contents entries, and the book's printed "Contents" page as text when it has one;
//      never the rest of the book's text. `book` is null for a reader's own book.
// Out: { chapters: [{ id, name }] }: the entries where chapters start, in book order, each with its
//      own name taken from its entry's title ("" when it has only a number).
//
// A Gutenberg book's answer is kept, so the next reader of the same book gets it with no AI use.
// Each new answer counts one "find_chapters" use (5 a day per person, 50 for the app).

import { askSarvam } from "../_shared/sarvam.ts";
import { HttpError, LIMITS, list, object, serveJson, serverRpc, takeAIUse, text } from "../_shared/server.ts";
import { type Chapter, checkedChapters } from "./check.ts";
import { chaptersMessages, CHAPTERS_SCHEMA, type Entry } from "./prompt.ts";

const MAX_TITLE = 300;
/** The longest reply, for a book with 500 entries or more. `LIMITS.find_chapters` counts on it. */
const MAX_REPLY_TOKENS = 12_000;

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const book = body.book === null || body.book === undefined ? null : text(body.book, "book", 40);
  if (book !== null && !/^gutenberg-[0-9]+$/.test(book)) throw new HttpError(400, "bad_book");
  const title = body.title ? text(body.title, "title", MAX_TITLE) : null;
  const entries = list(body.entries, "entries", LIMITS.find_chapters.entries).map(entry);
  const printed = body.printed ? text(body.printed, "printed", LIMITS.find_chapters.printed) : null;
  if (!entries.length) throw new HttpError(400, "bad_entries");
  entries.forEach((e, index) => {
    if (e.id !== index) throw new HttpError(400, "bad_entries");
  });

  const key = book ? await contentsKey(entries, printed) : null;
  if (book && key) {
    const saved = await serverRpc("saved_chapter_plan", { for_book: book, for_contents: key });
    if (saved) return { chapters: checkedChapters(saved, entries) };
  }

  await takeAIUse(userId, "find_chapters");
  const chapters: Chapter[] = await askSarvam({
    name: "find_chapters",
    schema: CHAPTERS_SCHEMA,
    messages: chaptersMessages(title, entries, printed),
    // A cut-off reply can't be read, and the app then never asks again for that book, so a long
    // book gets room for its whole list: about 20 tokens a chapter (PR #6 review).
    maxTokens: Math.min(MAX_REPLY_TOKENS, 2_000 + 20 * entries.length),
    check: (json) => checkedChapters(json.chapters, entries),
  });
  if (book && key) {
    await serverRpc("save_chapter_plan", { for_book: book, for_contents: key, found: chapters });
  }
  return { chapters };
}, 300_000);

function entry(value: unknown): Entry {
  const e = object(value, "entries");
  const whole = (n: unknown, max: number) => {
    if (!Number.isInteger(n) || (n as number) < 0 || (n as number) > max) throw new HttpError(400, "bad_entries");
    return n as number;
  };
  // An entry can have no title, like a picture's link.
  const title = typeof e.title === "string" ? e.title.replace(/\s+/g, " ").trim().slice(0, MAX_TITLE) : "";
  return {
    id: whole(e.id, 100_000),
    title,
    level: whole(e.level, 20),
    file: whole(e.file, 100_000),
    words: whole(e.words, 10_000_000),
    at: whole(e.at, 1000),
  };
}

// Goes up when the prompt changes, so answers kept from an older prompt aren't given again.
const PROMPT_VERSION = 2;

/** The same contents always give the same key, whoever sends them. */
async function contentsKey(entries: Entry[], printed: string | null): Promise<string> {
  const canonical = JSON.stringify({
    prompt: PROMPT_VERSION,
    entries: entries.map((e) => [e.id, e.title, e.level, e.file, e.words, e.at]),
    printed,
  });
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(canonical));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}
