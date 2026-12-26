// POST /functions/v1/hear-question
// Turns a spoken question into text with Sarvam Dictate. Send the text on to translate-question.
// Dictate is Saaras v4 plus Sarvam 105B: the "clean" style takes out "umm", repeats and false
// starts, and adds punctuation. It never translates: translate-question does that.
// When Dictate finds no language, the app sends no spokenLanguage, and translate-question
// finds the language from the text, as it does for typed questions.
//
// In:  { audio } - an M4A or WAV file in base64, up to 30 seconds
// Out: { text, language } - text in English letters, for the chat. When nothing was heard,
//      text is "". language is null when it isn't one the AI member speaks.

import { isEnglishLetters, languageFromSarvam } from "../_shared/languages.ts";
import { callSarvam } from "../_shared/sarvam.ts";
import { HttpError, object, serveJson, takeAIUse } from "../_shared/server.ts";

// 30 seconds of 16 kHz WAV is 960,000 bytes. M4A is much smaller.
const MAX_AUDIO_BYTES = 1_000_000;

serveJson(async (input, userId) => {
  const audio = audioFile(object(input, "body").audio);

  await takeAIUse(userId, "hear");

  const form = new FormData();
  form.append("file", audio);
  form.append("model", "dictate-v1-2026-11-05"); // pinned, so a new snapshot can't change replies
  form.append("mode", "translit"); // English letters
  form.append("language_code", "auto"); // finds the language by itself
  form.append("style", JSON.stringify({ preset: "clean" }));

  const reply = await callSarvam("hear_question", "/v2/dictate", form).catch((error) => {
    // Sarvam couldn't read the file, or it is longer than 30 seconds.
    if (error instanceof HttpError && error.code === "ai_refused") throw new HttpError(400, "bad_audio");
    throw error;
  });

  // When the clean-up step fails, Dictate still answers: `text` is then the raw transcript.
  if (reply.degraded) console.warn(JSON.stringify({ name: "hear_question", degraded: reply.degraded }));
  const text = typeof reply.text === "string" ? reply.text.trim() : "";
  if (!isEnglishLetters(text)) throw new HttpError(502, "bad_reply");
  return { text, language: text ? languageFromSarvam(reply.language_code) : null };
}, Math.ceil(MAX_AUDIO_BYTES * 4 / 3) + 100);

/** Checks the file before it costs anything. */
function audioFile(value: unknown): File {
  let bytes: Uint8Array<ArrayBuffer>;
  try {
    bytes = Uint8Array.from(atob(value as string), (letter) => letter.charCodeAt(0));
  } catch {
    throw new HttpError(400, "bad_audio");
  }
  if (bytes.length > MAX_AUDIO_BYTES) throw new HttpError(413, "too_long");
  const mark = (start: number) => String.fromCharCode(...bytes.subarray(start, start + 4));
  if (mark(4) === "ftyp") return new File([bytes], "question.m4a", { type: "audio/mp4" });
  if (mark(0) === "RIFF" && mark(8) === "WAVE") return new File([bytes], "question.wav", { type: "audio/wav" });
  throw new HttpError(400, "bad_audio");
}
