-- Ask AI in club chat (ticket 6.5): an AI member answers a friend's question in the club chat.
-- Only our server writes these answers (the ask function, with the server's key).
-- The app can still insert only club_id, body, chapter and for_everyone, so it can't fake an AI answer.
--
-- The answer carries the asker's chapter, so "See messages up to your chapter" and hidden_messages
-- keep it from friends who haven't reached that chapter. Nothing new is security definer.

alter table public.messages
  -- The friend who asked. Their own message, the question, is the one before it.
  add column asked_by uuid references public.profiles (id) on delete set null,
  -- The book's own line that backs the answer, and its chapter. Empty for "no spoiler" and "not found".
  add column quote_text text check (char_length(quote_text) between 1 and 2500),
  add column quote_chapter integer check (quote_chapter >= 1),
  -- The same answer in the language's own letters, only for Listen. The chat shows body.
  add column voice_text text check (char_length(voice_text) between 1 and 1000),
  -- The language of the answer, which the voice needs ("hi-IN"). Hindi and Marathi share their letters.
  add column voice_language text check (
    voice_language in ('en-IN', 'hi-IN', 'bn-IN', 'ta-IN', 'te-IN', 'kn-IN', 'ml-IN', 'mr-IN', 'gu-IN', 'pa-IN', 'od-IN')
  ),
  add constraint messages_ai_fields_check check (
    ai_member is not null
    or (asked_by is null and quote_text is null and quote_chapter is null and voice_text is null and voice_language is null)
  ),
  add constraint messages_voice_check check ((voice_text is null) = (voice_language is null)),
  add constraint messages_quote_check check (
    (quote_text is null) = (quote_chapter is null) and (quote_chapter is null or quote_chapter <= chapter)
  );

create index messages_asked_by_idx on public.messages (asked_by);

-- The asker always sees the answer to their own question, as they see their own messages.
-- Everyone else: same rule as before.
alter policy "See messages up to your chapter" on public.messages
  using (
    sender_id = (select auth.uid())
    or asked_by = (select auth.uid())
    or exists (
      select 1 from public.members m
      where m.club_id = messages.club_id
        and m.user_id = (select auth.uid())
        and (messages.for_everyone or m.current_chapter >= messages.chapter)
    )
  );
