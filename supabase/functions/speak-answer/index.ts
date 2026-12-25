// POST /functions/v1/speak-answer
// Reads an answer aloud. Each call costs money, so the app keeps the audio for replays.
//
// In:  { text, language, voice? } - the `voiceText` from ask, the language it is in,
//      and the AI member's voice (one of VOICES; shubh when left out)
// Out: { audio } - an MP3 file in base64

import { isLanguage, isOwnLetters } from "../_shared/languages.ts";
import { callSarvam } from "../_shared/sarvam.ts";
import { HttpError, object, serveJson, takeAIUse, text } from "../_shared/server.ts";
import { MAX_VOICE_TEXT } from "../_shared/voice.ts";

// Bulbul v3, because each of its voices speaks all our languages. The v4 voices don't.
const MODEL = "bulbul:v3";
// One voice for each AI member (SPEC.md): Margo, Quill, Paige.
const VOICES = ["ishita", "shubh", "priya"];
const DEFAULT_VOICE = "shubh";

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const language = body.language;
  if (!isLanguage(language)) throw new HttpError(400, "bad_language");
  const words = text(body.text, "text", MAX_VOICE_TEXT);
  if (!isOwnLetters(words, language)) throw new HttpError(400, "bad_text");
  const voice = body.voice ?? DEFAULT_VOICE;
  if (typeof voice !== "string" || !VOICES.includes(voice)) throw new HttpError(400, "bad_voice");

  await takeAIUse(userId, "speak");

  const reply = await callSarvam("speak_answer", "/text-to-speech", {
    text: words,
    language_code: language,
    model: MODEL,
    speaker: voice,
    output_audio_codec: "mp3",
    enable_preprocessing: true, // says years and numbers the right way
  });
  console.log(JSON.stringify({ name: "speak_answer", characters: words.length }));

  const audio = reply.audios?.[0];
  if (typeof audio !== "string" || !audio) throw new HttpError(502, "bad_reply");
  return { audio };
});
