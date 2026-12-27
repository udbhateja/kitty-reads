-- Delete my account (ticket 11.8, Uday 28 Dec): a deleted friend's messages stay in the club chat,
-- shown as "Neha (Deleted)". The message loses its link to the account (sender_id is cleared)
-- and keeps only the name. The app adds " (Deleted)".
--
-- Everything else of theirs goes with the login (on delete cascade): profile, memberships,
-- AI use counts and meetings. A club where they are the only member goes too, with its chat and recaps.
-- Only our server (the delete-account function, with the server's key) runs this.

alter table public.messages
  add column deleted_sender_name text check (char_length(deleted_sender_name) between 1 and 40),
  -- A message comes from a person, an AI member, or a person who deleted their account. Only one.
  drop constraint messages_check,
  add constraint messages_check check (num_nonnulls(sender_id, ai_member, deleted_sender_name) = 1);

-- The placeholder for a later chapter's message shows who wrote it, so it keeps the name too.
alter table public.hidden_messages
  add column deleted_sender_name text check (char_length(deleted_sender_name) between 1 and 40);

-- The app can't write this column: it may insert only club_id, body, chapter and for_everyone,
-- and only with its own sender_id (no change to the grants or the access rules).

-- Before the login is deleted: drops the clubs where this user is alone, and keeps their
-- messages with the name only. Running it twice is safe.
create function public.delete_account_data(for_user uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  former_name text;
begin
  select name into former_name from public.profiles where id = for_user;
  former_name := coalesce(former_name, 'Reader');

  -- Clubs with no other member go, with their chat and recaps (on delete cascade).
  delete from public.clubs c
  where exists (select 1 from public.members m where m.club_id = c.id and m.user_id = for_user)
    and not exists (select 1 from public.members m where m.club_id = c.id and m.user_id <> for_user);

  update public.messages
  set deleted_sender_name = former_name, sender_id = null
  where sender_id = for_user;

  update public.hidden_messages
  set deleted_sender_name = former_name, sender_id = null
  where sender_id = for_user;
end;
$$;

-- People can't call this. If they could, anyone could hide someone else's messages behind "(Deleted)".
revoke execute on function public.delete_account_data(uuid) from public, anon, authenticated;
grant execute on function public.delete_account_data(uuid) to service_role;
