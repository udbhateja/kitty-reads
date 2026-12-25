-- How far a member is into their current chapter: 0 is the start, 1 is the end.
-- The rule "Update your own progress" already keeps this to your own row.
alter table public.members
  add column chapter_progress real not null default 0 check (chapter_progress between 0 and 1);
grant update (chapter_progress) on public.members to authenticated;

-- The sender can let the whole club read a message. It still keeps its real chapter.
-- It is set when the message is sent, and the app can't change it later.
alter table public.messages
  add column for_everyone boolean not null default false;
grant insert (for_everyone) on public.messages to authenticated;

-- No spoilers: a message shows once you have reached its chapter, or if it is for everyone.
-- Live chat (Realtime) follows this rule too.
alter policy "See messages up to your chapter" on public.messages
  using (
    sender_id = (select auth.uid())
    or exists (
      select 1 from public.members m
      where m.club_id = messages.club_id
        and m.user_id = (select auth.uid())
        and (messages.for_everyone or m.current_chapter >= messages.chapter)
    )
  );
