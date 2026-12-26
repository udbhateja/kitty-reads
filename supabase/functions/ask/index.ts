// POST /functions/v1/ask
// Answers a question about the book, using only passages from chapters the reader has reached.
//
// In:  { bookTitle, author?, chapter, language, question, selectedLine?: { chapter, text },
//        passages: [{ chapter, text }], history?: [{ from: "reader" | "member", text }],
//        club?: { clubId, aiMember: 1 to 3 } }
//      `language` comes from translate-question, which runs first.
// Out: { kind: "answer" | "spoiler" | "not_found", answer, voiceText,
//        quote: { chapter, text } | null, suggestions: two strings, or none if they were bad }
//
// `answer` is in English letters, for the chat. `voiceText` is only for the voice.
// With `club`, the answer is also posted in that club's chat, and `messageId` is its id (club.ts).
// Before it goes back, Sarvam Prism checks that it gives nothing away (spoilerCheck.ts).

import { gurmukhiToEnglish } from "../_shared/gurmukhi.ts";
import { isEnglishLetters, isLanguage, isOwnLetters, LANGUAGES } from "../_shared/languages.ts";
import { askSarvam, BadReply, field, isWhole } from "../_shared/sarvam.ts";
import {
  chapterNumber, chatHistory, HttpError, list, object, serveJson, takeAIUse, text,
} from "../_shared/server.ts";
import { MAX_VOICE_TEXT } from "../_shared/voice.ts";
import { clubToAnswerIn, postInClub } from "./club.ts";
import { numberLines, type Passage } from "./lines.ts";
import { outsideNames } from "./names.ts";
import { ANSWER_SCHEMA, answerMessages } from "./prompt.ts";
import { type Reply, withoutSpoilers } from "./spoilerCheck.ts";

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const chapter = chapterNumber(body.chapter, "chapter");
  const language = body.language;
  if (!isLanguage(language)) throw new HttpError(400, "bad_language");
  const selected = body.selectedLine ? passage(body.selectedLine, "selectedLine", chapter) : null;
  const passages = list(body.passages, "passages", 10).map((item) => passage(item, "passages", chapter));
  // The selected line is numbered once, in its place, so the AI sees its quotation marks and the lines around it.
  // Only a line that no passage holds goes in on its own.
  const inPlace = selected && passages.some((item) => holds(item.text, selected.text));
  const lines = numberLines(selected && !inPlace ? [selected, ...passages] : passages);
  const question = {
    bookTitle: text(body.bookTitle, "bookTitle", 300),
    author: body.author ? text(body.author, "author", 200) : null,
    chapter,
    language,
    question: text(body.question, "question", 1000),
  };
  const history = chatHistory(body.history);
  const messages = answerMessages({ ...question, selectedLine: selected?.text ?? null, history }, lines);
  // What the reader has seen: a name from anywhere else came from the model's own memory.
  const seen = [...lines.map((line) => line.text), question.question, selected?.text ?? "", ...history.map((turn) => turn.text)];

  // Checked before Sarvam and the daily count, so a wrong club costs nothing.
  const club = await clubToAnswerIn(body.club, userId, chapter);

  // One use covers the answer and its spoiler check.
  await takeAIUse(userId, "ask");

  const reply = await askSarvam<Reply>({
    name: "book_answer",
    schema: ANSWER_SCHEMA,
    messages,
    maxTokens: 2500,
    check: (json, lastTry) => {
      const kind = field(json, "kind");
      let answer = field(json, "answer");
      const voiceText = field(json, "voiceText");

      if (!["answer", "spoiler", "not_found"].includes(kind)) throw new BadReply("unknown kind");
      // Punjabi replies sometimes keep Gurmukhi letters in the chat copy, even after being told.
      // On the last try the code turns them into English letters, so the reader gets an answer, not an error.
      if (lastTry && language === "pa-IN" && !isEnglishLetters(answer)) {
        console.warn(JSON.stringify({ name: "book_answer", fixed: "gurmukhi_in_answer" }));
        answer = gurmukhiToEnglish(answer);
      }
      if (!isEnglishLetters(answer)) throw new BadReply("answer must use English letters only");
      if (!isOwnLetters(voiceText, language)) {
        throw new BadReply(`voiceText must be in ${LANGUAGES[language].letters} letters`);
      }
      if (!isWhole(answer) || !isWhole(voiceText)) {
        throw new BadReply("answer and voiceText must be whole sentences, with no double quotation marks inside");
      }
      if (voiceText.length > MAX_VOICE_TEXT) throw new BadReply("voiceText must be under 80 words");
      // A good answer matters more than the suggestions, so the last try can go without them.
      const suggestions = usableSuggestions(json.suggestions);
      if (!suggestions && !lastTry) throw new BadReply("suggestions must be 2 questions in English letters");

      // A name the reader hasn't seen may come from later in the book, so it gets one more try.
      // The last try goes through: Prism still checks it, and the reader should not get an error.
      const outside = outsideNames([answer, ...(suggestions ?? [])].join("\n"), seen);
      if (outside.length) {
        if (!lastTry) throw new BadReply(`use only names written in the BOOK LINES; ${outside.join(", ")} is not in them`);
        console.warn(JSON.stringify({ name: "book_answer", outsideNames: outside.length }));
      }

      const line = kind === "answer" ? lines.find((item) => item.number === json.line) : undefined;
      if (kind === "answer" && !line) throw new BadReply("line must be the number of a BOOK LINE");

      return {
        kind,
        answer,
        voiceText,
        quote: line ? { chapter: line.chapter, text: line.text } : null,
        suggestions: suggestions ?? [],
      };
    },
  });
  const checked = await withoutSpoilers(reply, question);
  if (!club) return checked;
  return { ...checked, messageId: await postInClub(club, userId, checked, language) };
});

function usableSuggestions(value: unknown): string[] | null {
  if (!Array.isArray(value) || value.length !== 2) return null;
  const good = value.every((item) => typeof item === "string" && isWhole(item) && isEnglishLetters(item));
  return good ? value.map((item) => item.trim()) : null;
}

/** True when the passage has the line in it. Spaces are matched loosely. */
function holds(passage: string, line: string): boolean {
  const tidy = (text: string) => text.replace(/\s+/g, " ").trim();
  return tidy(passage).includes(tidy(line));
}

// The no-spoiler rule in code: a passage from a later chapter stops the whole request.
function passage(value: unknown, name: string, readerChapter: number): Passage {
  const item = object(value, name);
  const chapter = chapterNumber(item.chapter, name);
  if (chapter > readerChapter) throw new HttpError(400, "later_chapter");
  return { chapter, text: text(item.text, name, 2500) };
}
