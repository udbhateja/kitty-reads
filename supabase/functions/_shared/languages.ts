// The languages the AI member speaks. The chat shows English letters.
// The voice reads the language's own letters.

export const LANGUAGES = {
  "en-IN": { name: "English", letters: "English", check: /\p{Script=Latin}/u },
  "hi-IN": { name: "Hindi", letters: "देवनागरी", check: /\p{Script=Devanagari}/u },
  "bn-IN": { name: "Bengali", letters: "বাংলা", check: /\p{Script=Bengali}/u },
  "ta-IN": { name: "Tamil", letters: "தமிழ்", check: /\p{Script=Tamil}/u },
  "te-IN": { name: "Telugu", letters: "తెలుగు", check: /\p{Script=Telugu}/u },
  "kn-IN": { name: "Kannada", letters: "ಕನ್ನಡ", check: /\p{Script=Kannada}/u },
  "ml-IN": { name: "Malayalam", letters: "മലയാളം", check: /\p{Script=Malayalam}/u },
  "mr-IN": { name: "Marathi", letters: "देवनागरी", check: /\p{Script=Devanagari}/u },
  "gu-IN": { name: "Gujarati", letters: "ગુજરાતી", check: /\p{Script=Gujarati}/u },
  "pa-IN": { name: "Punjabi", letters: "ਗੁਰਮੁਖੀ", check: /\p{Script=Gurmukhi}/u },
  "od-IN": { name: "Odia", letters: "ଓଡ଼ିଆ", check: /\p{Script=Oriya}/u },
};
export type Language = keyof typeof LANGUAGES;

export function isLanguage(value: unknown): value is Language {
  return typeof value === "string" && Object.hasOwn(LANGUAGES, value);
}

/**
 * Our code for a language code from Sarvam, or null when the AI member doesn't speak it.
 * Dictate calls Odia "or-IN"; our other calls use "od-IN".
 */
export function languageFromSarvam(code: unknown): Language | null {
  const ours = code === "or-IN" ? "od-IN" : code;
  return isLanguage(ours) ? ours : null;
}

/** True when every letter is an English (Latin) one. Numbers and signs are fine. */
export function isEnglishLetters(text: string): boolean {
  return !/(?!\p{Script=Latin})\p{L}/u.test(text);
}

/** True when the voice copy uses the right letters for its language. */
export function isOwnLetters(text: string, language: Language): boolean {
  return language === "en-IN" ? isEnglishLetters(text) : LANGUAGES[language].check.test(text);
}
