// Finds names in a reply that the reader has not seen: not in the book lines, the chat or the question.
// Such a name comes from the model's own memory of the book, and may belong to a later chapter.
//
// A name is a word with a capital letter inside a sentence, or a word after a title ("Dr. Watson").
// Replies in other languages are typed in English letters with names in capitals, so this works for them too.

const TITLE = /\b(?:Dr|Mr|Mrs|Ms|Miss|Sir|Lady|Lord|Inspector|Captain|Colonel|Professor)\.?\s+([\p{Lu}][\p{L}\p{M}'’-]*)/gu;
const CAPITALISED = /[\p{Lu}][\p{Ll}\p{M}'’-]{3,}/gu;
// Before these, a capital letter starts a sentence or a quote, so it says nothing.
const STARTS = /(^|[.!?…:;\n"'‘“(\[])\s*$/u;

// Words that are written with a capital letter but are not names from a book.
const NOT_NAMES = new Set(
  ("english hindi bengali tamil telugu kannada malayalam marathi gujarati punjabi odia chapter chapters " +
    "monday tuesday wednesday thursday friday saturday sunday january february march april june july " +
    "august september october november december god " +
    // Titles on their own: "Doctor ne kaha" is Dr. Mortimer, whom the book calls "Dr.".
    "doctor mister madam madame sir lady lord miss inspector captain colonel professor")
    .split(" "),
);

/** The names in `reply` that none of `seen` has. A name also counts as seen by its start ("Mortimerji"). */
export function outsideNames(reply: string, seen: string[]): string[] {
  const seenWords = new Set(seen.join(" ").toLowerCase().split(/[^\p{L}\p{M}]+/u).filter(Boolean));
  const found = new Set<string>();
  for (const match of reply.matchAll(TITLE)) found.add(match[1]);
  for (const match of reply.matchAll(CAPITALISED)) {
    if (!STARTS.test(reply.slice(0, match.index))) found.add(match[0]);
  }
  return [...found].filter((name) => {
    const word = name.toLowerCase().replace(/['’-].*$/u, "");
    if (word.length < 3 || NOT_NAMES.has(word)) return false;
    const start = word.slice(0, 5);
    return ![...seenWords].some((other) => other.startsWith(start) || (other.length >= 4 && word.startsWith(other)));
  });
}
