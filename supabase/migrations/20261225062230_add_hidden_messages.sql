-- Shows that a message from a later chapter exists: who wrote it and its chapter, never its words.
-- One row for each message that can be hidden. The id is the message's own id.
create table public.hidden_messages (
  id bigint primary key references public.messages (id) on delete cascade,
  club_id uuid not null,
  sender_id uuid,
  ai_member smallint,
  chapter integer not null,
  created_at timestamptz not null
);
create index hidden_messages_club_id_id_idx on public.hidden_messages (club_id, id);

-- The database fills it in. The app can only read it.
create function private.note_hidden_message()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.hidden_messages (id, club_id, sender_id, ai_member, chapter, created_at)
  values (new.id, new.club_id, new.sender_id, new.ai_member, new.chapter, new.created_at);
  return null;
end;
$$;
revoke execute on function private.note_hidden_message() from public, anon, authenticated;

-- Chapter 1 and "for everyone" messages are never hidden.
create trigger on_message_that_can_be_hidden
  after insert on public.messages
  for each row
  when (new.chapter > 1 and not new.for_everyone)
  execute function private.note_hidden_message();

-- Messages that were sent before this table existed.
insert into public.hidden_messages (id, club_id, sender_id, ai_member, chapter, created_at)
select id, club_id, sender_id, ai_member, chapter, created_at
from public.messages
where chapter > 1 and not for_everyone;

revoke all on public.hidden_messages from anon, authenticated;
grant select on public.hidden_messages to authenticated;
alter table public.hidden_messages enable row level security;

-- Only for members who haven't reached the chapter. The row goes away when they do.
create policy "See that a later message exists" on public.hidden_messages
  for select to authenticated
  using (
    sender_id is distinct from (select auth.uid())
    and exists (
      select 1 from public.members m
      where m.club_id = hidden_messages.club_id
        and m.user_id = (select auth.uid())
        and m.current_chapter < hidden_messages.chapter
    )
  );

alter publication supabase_realtime add table public.hidden_messages;
