// POST /functions/v1/translate-line
// Puts a line the reader picked in the book into their language, with Sarvam Translate.
//
// In:  { line, chapter, reachedChapter, language } - `line` is from `chapter`, no longer than
//      `LIMITS.translate_line.characters`, and `language` is the one to translate into.
// Out: { translation } - in English letters.
//
// The line is only ever text to translate: the Translate product takes no instructions.

import { isEnglishLetters, isLanguage } from "../_shared/languages.ts";
import { callSarvam } from "../_shared/sarvam.ts";
import { chapterNumber, HttpError, LIMITS, object, serveJson, takeAIUse, text } from "../_shared/server.ts";

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const reached = chapterNumber(body.reachedChapter, "reachedChapter");
  // The no-spoiler rule in code: a line from a later chapter goes nowhere.
  if (chapterNumber(body.chapter, "chapter") > reached) throw new HttpError(400, "later_chapter");
  const language = body.language;
  if (!isLanguage(language)) throw new HttpError(400, "bad_language");
  const line = text(body.line, "line", LIMITS.translate_line.characters);

  // One retry for a reply we can't show.
  // Each try costs money, so each one counts against the day's limit.
  for (let attempt = 1; attempt <= 2; attempt++) {
    await takeAIUse(userId, "translate_line");
    const reply = await callSarvam("translate_line", "/translate", {
      input: line,
      source_language_code: "auto", // Books come in many languages.
      target_language_code: language,
      model: "mayura:v1", // The Translate model that can write English letters.
      mode: "modern-colloquial", // The way people talk, like the AI member.
      output_script: language === "en-IN" ? undefined : "roman",
      numerals_format: "international",
    });
    console.log(JSON.stringify({ name: "translate_line", characters: line.length }));

    const translation = typeof reply.translated_text === "string" ? reply.translated_text.trim() : "";
    if (translation && isEnglishLetters(translation)) return { translation };
    console.warn(`translate_line: bad reply, try ${attempt}`);
  }
  throw new HttpError(502, "bad_reply");
}, 5_000);
