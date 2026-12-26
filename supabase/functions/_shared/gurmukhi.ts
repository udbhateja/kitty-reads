// Turns Gurmukhi (Punjabi) letters into English letters, the way people chat ("hun tak ki hoya").
// Only a safety net: the AI writes the chat copy itself, and this runs only when it put
// Gurmukhi letters there twice in a row. Rough but readable beats an error.

const CONSONANTS: Record<string, string> = {
  "ਕ": "k", "ਖ": "kh", "ਗ": "g", "ਘ": "gh", "ਙ": "ng",
  "ਚ": "ch", "ਛ": "chh", "ਜ": "j", "ਝ": "jh", "ਞ": "nj",
  "ਟ": "t", "ਠ": "th", "ਡ": "d", "ਢ": "dh", "ਣ": "n",
  "ਤ": "t", "ਥ": "th", "ਦ": "d", "ਧ": "dh", "ਨ": "n",
  "ਪ": "p", "ਫ": "ph", "ਬ": "b", "ਭ": "bh", "ਮ": "m",
  "ਯ": "y", "ਰ": "r", "ਲ": "l", "ਵ": "v", "ੜ": "r",
  "ਸ": "s", "ਹ": "h", "ਸ਼": "sh", "ਖ਼": "kh", "ਗ਼": "gh", "ਜ਼": "z", "ਫ਼": "f", "ਲ਼": "l",
};
// The same letter with a dot under it (nukta), when it is typed as two signs.
const WITH_DOT: Record<string, string> = { "ਸ": "sh", "ਖ": "kh", "ਗ": "gh", "ਜ": "z", "ਫ": "f", "ਲ": "l" };
const VOWELS: Record<string, string> = {
  "ਅ": "a", "ਆ": "a", "ਇ": "i", "ਈ": "i", "ਉ": "u", "ਊ": "u", "ਏ": "e", "ਐ": "ai", "ਓ": "o", "ਔ": "au",
};
const VOWEL_SIGNS: Record<string, string> = {
  "ਾ": "a", "ਿ": "i", "ੀ": "i", "ੁ": "u", "ੂ": "u", "ੇ": "e", "ੈ": "ai", "ੋ": "o", "ੌ": "au",
};
const NASAL = new Set(["ਂ", "ੰ", "ਁ"]);
const DOT = "਼";
const DOUBLE = "ੱ"; // addak: the next consonant is said twice
const NO_VOWEL = "੍"; // virama: joins the next consonant

type Unit = { letters: string; vowel: string | null; inherent: boolean; nasal: boolean; doubled: boolean };

/** English letters for every run of Gurmukhi in the text. Everything else stays as it is. */
export function gurmukhiToEnglish(text: string): string {
  const out = text
    .replace(/[\u0A66-\u0A6F]/g, (digit) => String(digit.charCodeAt(0) - 0x0A66))
    .replace(/[\u0A00-\u0A7F]+/g, word)
    .replace(/\s*।/g, ".");
  // Sentences start with a capital letter, like the AI's own chat copy.
  return out.replace(/(^|[.!?]\s+)([a-z])/g, (_, before, letter) => before + letter.toUpperCase());
}

function word(gurmukhi: string): string {
  const units: Unit[] = [];
  let doubleNext = false;
  const chars = [...gurmukhi];
  for (let i = 0; i < chars.length; i++) {
    const char = chars[i];
    const last = units.at(-1);
    if (CONSONANTS[char] !== undefined) {
      let letters = CONSONANTS[char];
      if (chars[i + 1] === DOT && WITH_DOT[char]) {
        letters = WITH_DOT[char];
        i++;
      }
      // A consonant after a virama is joined to the one before ("pr", "sv"), with no vowel between.
      if (last && last.vowel === null && !last.inherent && chars[i - 1] === NO_VOWEL) {
        last.letters += letters;
        last.inherent = true;
        continue;
      }
      units.push({ letters, vowel: null, inherent: true, nasal: false, doubled: doubleNext });
      doubleNext = false;
    } else if (VOWELS[char] !== undefined) {
      units.push({ letters: "", vowel: VOWELS[char], inherent: false, nasal: false, doubled: false });
    } else if (VOWEL_SIGNS[char] !== undefined && last) {
      last.vowel = VOWEL_SIGNS[char];
      last.inherent = false;
    } else if (NASAL.has(char) && last) {
      last.nasal = true;
    } else if (char === DOUBLE) {
      doubleNext = true;
    } else if (char === NO_VOWEL && last) {
      last.inherent = false;
    } else if (char === "ਃ") {
      units.push({ letters: "h", vowel: null, inherent: false, nasal: false, doubled: false });
    }
    // Anything else (signs we don't know, the ੳ and ੲ bases on their own) is left out.
  }

  return units.map((unit, i) => {
    // The "a" in a consonant is not said at the end of a word ("hun", not "huna"), or between
    // a vowel and a consonant that has its own vowel ("karda", not "karada").
    const before = units[i - 1];
    const after = units[i + 1];
    const silent = unit.inherent && units.length > 1 &&
      (!after || (before && hasVowel(before) && after.letters !== "" && !after.inherent));
    const vowel = unit.vowel ?? (unit.inherent && !silent ? "a" : "");
    // Said twice when a vowel follows: "dassia", "utte", but "tak", not "takk".
    const letters = unit.doubled && (after || unit.vowel !== null) ? unit.letters[0] + unit.letters : unit.letters;
    return letters + vowel + (unit.nasal && vowel ? "n" : "");
  }).join("");
}

function hasVowel(unit: Unit): boolean {
  return unit.vowel !== null || unit.inherent;
}
