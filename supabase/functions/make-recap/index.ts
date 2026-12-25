// POST /functions/v1/make-recap
// Writes the recap of a meeting that hear-meeting has heard: a short summary and who said what.
//
// In:  { meetingId, clubId, chapter, names: { "0": "Asha", "1": "Ravi" } }
//      clubId: the club the meeting was for; the caller must be a member. chapter: the furthest chapter
//      of the friends who spoke, for the "friend is behind" warning.
//      names: who each voice is, by hear-meeting's speaker labels. Give two labels the same name when
//      one person was heard as two voices. A voice left out is called "Speaker 1", "Speaker 2", ...
// Out: { recapId, language, summary, people: [{ name, points: one to three strings }] }
//      In the language people spoke most, typed in English letters. One item for each name.
//      It is saved in public.recaps (summary, speaker_lines = people, chapter), so the whole club sees it.
//
// It costs no extra use: hear-meeting counted the day's recap. A failed try can be tried again;
// after 3 failed tries the meeting fails for good and the recap use is given back.
// Once it works, the transcript is deleted and asking again gives the same recap.

import { isEnglishLetters, isLanguage, type Language } from "../_shared/languages.ts";
import { askSarvam, BadReply, field, isWhole } from "../_shared/sarvam.ts";
import { chapterNumber, HttpError, object, serveJson, serverRpc, serverSelect, text } from "../_shared/server.ts";
import type { MeetingLine } from "../_shared/meeting.ts";
import { type NamedLine, RECAP_SCHEMA, recapMessages } from "./prompt.ts";

const MAX_NAME = 40;
/** About an hour of talk. A 10 minute meeting is far below this. */
const MAX_TRANSCRIPT = 60_000;

export type Recap = { language: Language; summary: string; people: { name: string; points: string[] }[] };
type SavedRecap = Recap & { recapId: number };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

type Meeting = {
  state: "hearing" | "heard" | "done" | "failed";
  lines: MeetingLine[] | null;
  language: string | null;
  recap: SavedRecap | null;
};

serveJson(async (input, userId) => {
  const body = object(input, "body");
  const meetingId = body.meetingId;
  if (typeof meetingId !== "string" || !UUID.test(meetingId)) throw new HttpError(400, "bad_meetingId");
  const clubId = body.clubId;
  if (typeof clubId !== "string" || !UUID.test(clubId)) throw new HttpError(400, "bad_clubId");
  const chapter = chapterNumber(body.chapter, "chapter");

  const meeting = await serverRpc("check_meeting", { for_user: userId, meeting_id: meetingId }) as Meeting | null;
  if (!meeting) throw new HttpError(404, "no_meeting");
  if (meeting.state === "done" && meeting.recap) return meeting.recap;
  if (meeting.state === "hearing") throw new HttpError(409, "not_heard_yet");
  if (meeting.state !== "heard") throw new HttpError(410, "meeting_failed");
  const lines = meeting.lines ?? [];
  if (!lines.length) throw new HttpError(422, "nothing_heard");

  const named = namedLines(lines, voiceNames(body.names, lines));
  const names = [...new Set(named.map((line) => line.name))];
  const bookTitle = await clubBook(userId, clubId);
  // The language Sarvam heard most. The recap model guesses worse: it took Hindi with English words for English.
  const heard = isLanguage(meeting.language) ? meeting.language : null;

  let recap: Recap;
  try {
    recap = await askSarvam({
      name: "meeting_recap",
      schema: RECAP_SCHEMA,
      messages: recapMessages(bookTitle, names, named, heard),
      maxTokens: 1500,
      check: (json, lastTry) => checkRecap(json, names, lastTry, heard),
    });
  } catch (error) {
    const tries = await serverRpc("recap_failed", { meeting_id: meetingId }) as number;
    if (tries >= 3) throw new HttpError(502, "meeting_failed");
    throw error;
  }
  const recapId = await serverRpc("meeting_done", {
    meeting_id: meetingId,
    club: clubId,
    meeting_chapter: chapter,
    made_recap: recap,
  }) as number | null;
  console.log(JSON.stringify({ name: "meeting_recap", language: recap.language, people: recap.people.length }));
  if (recapId === null) {
    // Another call finished this meeting first. Give the recap it saved.
    const again = await serverRpc("check_meeting", { for_user: userId, meeting_id: meetingId }) as Meeting | null;
    if (again?.recap) return again.recap;
    throw new HttpError(409, "not_heard_yet");
  }
  return { recapId, ...recap };
});

/** The club's book. Throws 403 when the caller is not in the club. */
async function clubBook(userId: string, clubId: string): Promise<string> {
  const rows = await serverSelect(`members?select=clubs(book_title)&club_id=eq.${clubId}&user_id=eq.${userId}`);
  const club = (rows[0] as { clubs?: { book_title?: unknown } } | undefined)?.clubs;
  if (!club) throw new HttpError(403, "not_a_member");
  return typeof club.book_title === "string" ? club.book_title : "";
}

/** The name of each voice. Unnamed voices are "Speaker 1", "Speaker 2", ... in the order they first spoke. */
function voiceNames(value: unknown, lines: MeetingLine[]): Map<string, string> {
  const voices = [...new Set(lines.map((line) => line.speaker))];
  const given = value === undefined || value === null ? {} : object(value, "names");
  for (const key of Object.keys(given)) if (!voices.includes(key)) throw new HttpError(400, "bad_names");
  return new Map(voices.map((voice, index) => [
    voice,
    given[voice] === undefined ? `Speaker ${index + 1}` : text(given[voice], "names", MAX_NAME),
  ]));
}

/** The meeting with names, lines in a row from the same person joined. */
function namedLines(lines: MeetingLine[], names: Map<string, string>): NamedLine[] {
  const named: NamedLine[] = [];
  let length = 0;
  for (const line of lines) {
    const name = names.get(line.speaker) ?? line.speaker;
    length += line.text.length + name.length + 3;
    if (length > MAX_TRANSCRIPT) break;
    const last = named.at(-1);
    if (last?.name === name) last.text = `${last.text} ${line.text}`;
    else named.push({ name, text: line.text });
  }
  return named;
}

function checkRecap(json: Record<string, unknown>, names: string[], lastTry: boolean, heard: Language | null): Recap {
  const language = heard ?? json.language;
  if (!isLanguage(language)) throw new BadReply("language must be one of the codes");
  const summary = field(json, "summary");
  if (!isWhole(summary)) throw new BadReply("summary must end with a full sentence");
  if (!inEnglishLetters(summary, names)) throw new BadReply("summary must use English letters only");

  if (!Array.isArray(json.people)) throw new BadReply("people must be a list");
  const people = new Map<string, string[]>();
  for (const item of json.people) {
    const person = typeof item === "object" && item !== null ? item as Record<string, unknown> : {};
    const name = typeof person.name === "string" ? person.name.trim() : "";
    if (!names.includes(name)) throw new BadReply(`"${name}" is not one of the NAMES`);
    if (people.has(name)) throw new BadReply(`${name} is in people twice`);
    const points = Array.isArray(person.points)
      ? person.points.filter((point): point is string => typeof point === "string" && !!point.trim()).map((point) => point.trim())
      : [];
    if (!points.length) throw new BadReply(`${name} has no points`);
    if (!points.every((point) => inEnglishLetters(point, names))) throw new BadReply("points must use English letters only");
    people.set(name, points.slice(0, 3));
  }
  // On the last try a recap that leaves someone out is still worth showing.
  if (!lastTry && people.size < names.length) throw new BadReply("add one item for each of the NAMES");
  if (!people.size) throw new BadReply("people is empty");

  const ordered = names.flatMap((name) => {
    const points = people.get(name);
    return points ? [{ name, points }] : [];
  });
  return { language, summary, people: ordered };
}

/** English letters only, apart from the names, which people may type in any script. */
function inEnglishLetters(text: string, names: string[]): boolean {
  return isEnglishLetters(names.reduce((rest, name) => rest.split(name).join(" "), text));
}
