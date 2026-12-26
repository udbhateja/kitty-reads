// Ask AI in club chat (ticket 6.5). With `club` in the request, the answer is also posted
// to the club chat as the AI member's message, with the asker's chapter. Friends who haven't
// reached that chapter can't read it: the messages table's own rules hide it.
//
// Only this server writes AI messages. The app can't, so it can't fake one.

import { HttpError, object, serverInsert, serverSelect } from "../_shared/server.ts";
import type { Language } from "../_shared/languages.ts";
import type { Reply } from "./spoilerCheck.ts";

export type ClubAsk = { clubId: string; aiMember: number; chapter: number };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Checks `club` before any Sarvam call or daily count: the asker is in the club, and has
 * reached `chapter` there, like the rule for their own messages. Gives null without `club`.
 */
export async function clubToAnswerIn(value: unknown, userId: string, chapter: number): Promise<ClubAsk | null> {
  if (value === undefined || value === null) return null;
  const club = object(value, "club");
  const clubId = typeof club.clubId === "string" && UUID.test(club.clubId) ? club.clubId.toLowerCase() : null;
  if (!clubId) throw new HttpError(400, "bad_club");
  const aiMember = club.aiMember;
  if (!Number.isInteger(aiMember) || (aiMember as number) < 1 || (aiMember as number) > 3) {
    throw new HttpError(400, "bad_aiMember");
  }
  const rows = await serverSelect(
    `members?select=current_chapter&club_id=eq.${clubId}&user_id=eq.${encodeURIComponent(userId)}`,
  ) as { current_chapter: number }[];
  if (!rows.length) throw new HttpError(403, "not_in_club");
  if (rows[0].current_chapter < chapter) throw new HttpError(400, "later_chapter");
  return { clubId, aiMember: aiMember as number, chapter };
}

/** Posts the answer in the club chat. Gives the new message's id. */
export async function postInClub(club: ClubAsk, userId: string, reply: Reply, language: Language): Promise<number> {
  const row = await serverInsert("messages", {
    club_id: club.clubId,
    sender_id: null,
    ai_member: club.aiMember,
    asked_by: userId,
    body: reply.answer,
    chapter: club.chapter,
    voice_text: reply.voiceText,
    voice_language: language,
    quote_text: reply.quote?.text ?? null,
    quote_chapter: reply.quote?.chapter ?? null,
  }) as { id: number };
  return row.id;
}
