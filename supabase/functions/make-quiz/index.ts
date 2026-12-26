// POST /functions/v1/make-quiz
// Makes quiz questions about the book, using only passages from chapters the reader has finished.
//
// In:  { bookTitle, author?, finishedChapter, language, passages: [{ chapter, text }] }
//      `language` is the language of the reader's last chat, or "en-IN" before the first one.
// Out: { questions: [{ question, choices: four strings, right: 0 to 3, quote: { chapter, text } }] }
//      5 or 6 checked questions. The app shows 5; a 6th is a spare in case the app's own check drops one.
//      The AI is asked for 7, so one bad question can be dropped without asking again.
//      In other languages a second AI call checks each right choice against its line (check.ts).
//      If it would leave fewer than 5, the questions the code checked are used instead.
//
// Questions and choices are in English letters. The quote is the book's own line, never the AI's words.
// One quiz counts as one "ask" use, so it shares the 50 AI questions a day.

import { isEnglishLetters, isLanguage, type Language, LANGUAGES } from "../_shared/languages.ts";
import { askSarvam, BadReply } from "../_shared/sarvam.ts";
import { chapterNumber, HttpError, list, object, serveJson, takeAIUse, text } from "../_shared/server.ts";
import { type Line, numberLines, type Passage } from "../ask/lines.ts";
import { checkedByAI } from "./check.ts";
import { QUIZ_SCHEMA, quizMessages } from "./prompt.ts";

/** The app shows this many. */
const NEEDED = 5;
/** The app takes 5 or 6. */
const MOST = 6;
const MAX_QUESTION = 300;
const MAX_CHOICE = 120;

// "Why" asks for a reason, which a line rarely states plainly, so the right choice turns into a guess.
// The word for "why" in each language, typed in English letters.
const WHY_WORDS = [
  "why", // English
  "kyon", "kyun", "kyu", "kyoon", "kis liye", "kisliye", "kis wajah", // Hindi, Punjabi
  "keno", // Bengali
  "yen", "yaen", "edhukku", "ethukku", // Tamil
  "enduku", "endhuku", "yenduku", // Telugu
  "yaake", "yake", "yakke", // Kannada
  "enthinu", "enthukondu", "enthu kondu", // Malayalam
  "kashala", "kasha mule", "kashamule", // Marathi
  "kem", // Gujarati
  "kahinki", // Odia
];

// Small words that say nothing about the answer. Numbers always count, so they are not here.
const SMALL_WORDS = new Set(
  ("the and but for from with into onto upon was were been has had have his her hers him its they them " +
    "their she you your this that these those there then than not did does what who which when where how")
    .split(" "),
);

export type QuizQuestion = {
  question: string;
  choices: string[];
  right: number;
  quote: { chapter: number; text: string };
};

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const finishedChapter = chapterNumber(body.finishedChapter, "finishedChapter");
  const language = body.language;
  if (!isLanguage(language)) throw new HttpError(400, "bad_language");
  const passages = list(body.passages, "passages", 10).map((item) => passage(item, finishedChapter));
  if (!passages.length) throw new HttpError(400, "bad_passages");
  const lines = numberLines(passages);
  const messages = quizMessages({
    bookTitle: text(body.bookTitle, "bookTitle", 300),
    author: body.author ? text(body.author, "author", 200) : null,
    finishedChapter,
    language,
  }, lines);

  await takeAIUse(userId, "ask");

  const made = await askSarvam({
    name: "book_quiz",
    schema: QUIZ_SCHEMA,
    messages,
    maxTokens: 2500,
    check: (json, lastTry) => goodQuestions(json.questions, lines, language, lastTry),
  });
  // In other languages a second AI check drops questions whose right choice is not really right.
  // When it leaves fewer than 5, it is more likely wrong than the quiz (it once kept 0 of 7 good
  // Hindi questions), so the quiz goes out as the code checked it, like when the check fails.
  const checked = await checkedByAI(made, language);
  if (checked.length < NEEDED) console.warn(JSON.stringify({ name: "quiz_check", kept: checked.length, used: "code_checked" }));
  const questions = checked.length >= NEEDED ? checked : made;
  return { questions: questions.slice(0, MOST) };
});

/** Every usable question, with its choices shuffled. Throws when fewer than 5 are usable. All are kept, so the second check has spares. */
function goodQuestions(value: unknown, lines: Line[], language: Language, lastTry = false): QuizQuestion[] {
  if (!Array.isArray(value)) throw new BadReply("questions must be a list");
  const good: QuizQuestion[] = [];
  const problems: string[] = [];
  value.forEach((item, index) => {
    const result = checkQuestion(item, lines, good, language, lastTry);
    if (typeof result === "string") problems.push(`question ${index + 1}: ${result}`);
    else good.push(shuffled(result));
  });
  if (good.length < NEEDED) throw new BadReply(problems.join("; ") || `make ${NEEDED} questions`);
  return good;
}

/** The question ready to use, or what is wrong with it. */
function checkQuestion(
  item: unknown,
  lines: Line[],
  earlier: QuizQuestion[],
  language: Language,
  lastTry = false,
): QuizQuestion | string {
  if (typeof item !== "object" || item === null) return "not an object";
  const { question, choices, right, line, proof, rightInEnglish } = item as Record<string, unknown>;

  if (typeof question !== "string" || !question.trim()) return "question is empty";
  if (question.length > MAX_QUESTION) return "question is too long";
  if (!isEnglishLetters(question)) return "question must use English letters only";
  if (WHY_WORDS.some((word) => ` ${plain(question)} `.includes(` ${word} `))) {
    return "never ask why; ask who, what, where, when or how many";
  }

  if (!Array.isArray(choices) || choices.length !== 4) return "choices must be 4 answers";
  if (!choices.every((choice) => typeof choice === "string" && choice.trim())) return "a choice is empty";
  const answers = choices.map((choice: string) => choice.trim());
  if (answers.some((choice) => choice.length > MAX_CHOICE)) return "a choice is too long";
  if (!answers.every(isEnglishLetters)) return "choices must use English letters only";
  // In another language, a choice left in English ("a married couple named Barrymore") stands out.
  // The last try lets it through, so the reader still gets a quiz.
  if (language !== "en-IN" && !lastTry && answers.some((choice) => inEnglish(choice, language))) {
    return `write every choice in ${LANGUAGES[language].name}, not in English`;
  }
  if (new Set(answers.map(plain)).size !== 4) return "choices must be 4 different answers";

  if (!Number.isInteger(right) || (right as number) < 0 || (right as number) > 3) return "right must be 0, 1, 2 or 3";
  const source = lines.find((item) => item.number === line);
  if (!source) return "line must be the number of a BOOK LINE";
  // Copying the words that prove the answer keeps the right choice true to the book, also in another language.
  if (typeof proof !== "string" || !plain(proof)) return "proof is empty";
  if (!` ${plain(source.text)} `.includes(` ${plain(proof)} `)) return "proof must be words copied from its line";
  // The same check in every language: the right answer, in English, is made of its line's words.
  // A right choice the AI made up ("held from behind" for "carrying it behind") fails here.
  if (typeof rightInEnglish !== "string" || !contentWords(rightInEnglish).length || !isEnglishLetters(rightInEnglish)) {
    return "rightInEnglish is empty";
  }
  if (!onlyWordsOf(rightInEnglish, source.text)) return "rightInEnglish must use only words from its line";

  const asked = endsAsQuestion(question.trim());
  // A short right choice like "Yes" can be in any question, so only longer ones count.
  const rightChoice = plain(answers[right as number]);
  if (rightChoice.length >= 4 && ` ${plain(asked)} `.includes(` ${rightChoice} `)) {
    return "the question gives the answer away";
  }
  if (earlier.some((other) => plain(other.question) === plain(asked))) return "the same question twice";
  // "Spaniel" next to "Curly-haired spaniel" makes two right choices.
  if (answers.some((choice, index) => index !== right && partOf(plain(choice), rightChoice))) {
    return "a wrong choice is part of the right one";
  }
  // In English the right choice can be held up against its line. Other languages are translated, so they can't.
  if (language === "en-IN" && !usesWordsOf(answers[right as number], source.text)) {
    return "the right choice must use words from its line";
  }

  return { question: asked, choices: answers, right: right as number, quote: { chapter: source.chapter, text: source.text } };
}

/** The AI tends to put the right choice in the same places, so the order is picked here. */
function shuffled(question: QuizQuestion): QuizQuestion {
  const order = [0, 1, 2, 3];
  const random = crypto.getRandomValues(new Uint32Array(4));
  for (let i = order.length - 1; i > 0; i--) {
    const j = random[i] % (i + 1);
    [order[i], order[j]] = [order[j], order[i]];
  }
  return { ...question, choices: order.map((i) => question.choices[i]), right: order.indexOf(question.right) };
}

// Small English words that no Indian language typed in English letters uses. "the" is Hindi and Punjabi
// too ("log the"), and "to" and "is" are Hindi, so they don't count.
const ENGLISH_WORDS = new Set("a an of his her their its was were and named with on at from by".split(" "));

/** True when the choice has a small English word, so it was left in English. */
function inEnglish(choice: string, language: Language): boolean {
  const words = plain(choice).split(" ");
  const theCounts = language !== "hi-IN" && language !== "pa-IN";
  return words.some((word) => ENGLISH_WORDS.has(word) || (theCounts && word === "the"));
}

/** True when the choice has a word that carries meaning and is in the line too ("carrying" matches "carry"). */
function usesWordsOf(choice: string, line: string): boolean {
  const lineWords = plain(line).split(" ");
  return contentWords(choice).some((word) => inWords(word, lineWords));
}

/** True when every word that carries meaning is in the line. */
function onlyWordsOf(answer: string, line: string): boolean {
  const lineWords = plain(line).split(" ");
  return contentWords(answer).every((word) => inWords(word, lineWords));
}

function contentWords(text: string): string[] {
  return plain(text).split(" ").filter((word) => /\d/.test(word) || (word.length >= 3 && !SMALL_WORDS.has(word)));
}

function inWords(word: string, words: string[]): boolean {
  return words.some((other) => other === word || (word.length >= 5 && other.startsWith(word.slice(0, 5))));
}

/** True when one plain answer is the other one, or all of it is inside the other one. */
function partOf(a: string, b: string): boolean {
  return ` ${a} `.includes(` ${b} `) || ` ${b} `.includes(` ${a} `);
}

/** Lowercase letters and numbers, single spaces: for comparing answers. */
function plain(text: string): string {
  return text.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean).join(" ");
}

function endsAsQuestion(text: string): string {
  return /[?.!।…]['"’”)\]]*$/.test(text) ? text : `${text}?`;
}

// The no-spoiler rule in code: a passage after the last finished chapter stops the whole request.
function passage(value: unknown, finishedChapter: number): Passage {
  const item = object(value, "passages");
  const chapter = chapterNumber(item.chapter, "passages");
  if (chapter > finishedChapter) throw new HttpError(400, "later_chapter");
  return { chapter, text: text(item.text, "passages", 2500) };
}
