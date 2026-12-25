// Splits the passages into numbered lines. The AI only gives a line number back,
// so the quote and its chapter always come from the book, never from the AI.

export type Passage = { chapter: number; text: string };
export type Line = { number: number; chapter: number; text: string };

const sentences = new Intl.Segmenter("en", { granularity: "sentence" });
// "Mr. Holmes" is not the end of a sentence.
const SHORT_TITLE = /(?:^|[\s"'“‘(])(?:Mr|Mrs|Ms|Dr|St|Prof|Capt|Col|Rev|Messrs)\.$/;

export function numberLines(passages: Passage[]): Line[] {
  const lines: Line[] = [];
  for (const passage of passages) {
    let open = "";
    for (const { segment } of sentences.segment(passage.text.replace(/\s+/g, " "))) {
      open += segment;
      if (SHORT_TITLE.test(open.trim())) continue;
      if (open.trim()) lines.push({ number: lines.length + 1, chapter: passage.chapter, text: open.trim() });
      open = "";
    }
    if (open.trim()) lines.push({ number: lines.length + 1, chapter: passage.chapter, text: open.trim() });
  }
  return lines;
}
