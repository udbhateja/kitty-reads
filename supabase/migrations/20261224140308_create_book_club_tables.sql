-- Kitty Reads: tables and access rules.
-- Books are never stored here. They stay on the phone.
-- Guests sign in anonymously, so they have the "authenticated" role.

-- Helpers live in "private", which the API does not expose.
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;


-- Tables ---------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 40),
  created_at timestamptz not null default now()
);

create table public.clubs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  invite_code text not null unique,
  book_title text not null check (char_length(btrim(book_title)) between 1 and 300),
  gutenberg_id integer check (gutenberg_id > 0), -- empty for an imported book
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.members (
  club_id uuid not null references public.clubs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  current_chapter integer not null default 1 check (current_chapter >= 1),
  joined_at timestamptz not null default now(),
  primary key (club_id, user_id)
);

-- A message comes from a person (sender_id) or an AI member (ai_member), never both.
create table public.messages (
  id bigint generated always as identity primary key,
  club_id uuid not null references public.clubs (id) on delete cascade,
  sender_id uuid default auth.uid() references public.profiles (id) on delete cascade,
  ai_member smallint check (ai_member between 1 and 3),
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  chapter integer not null check (chapter >= 1),
  created_at timestamptz not null default now(),
  check (num_nonnulls(sender_id, ai_member) = 1)
);

create table public.recaps (
  id bigint generated always as identity primary key,
  club_id uuid not null references public.clubs (id) on delete cascade,
  summary text not null,
  speaker_lines jsonb not null default '[]' check (jsonb_typeof(speaker_lines) = 'array'),
  created_at timestamptz not null default now()
);

create index clubs_created_by_idx on public.clubs (created_by);
create index members_user_id_idx on public.members (user_id);
create index messages_club_id_id_idx on public.messages (club_id, id);
create index messages_sender_id_idx on public.messages (sender_id);
create index recaps_club_id_idx on public.recaps (club_id);


-- Guest login: every new user gets a profile with the name they typed ---

create function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, name)
  values (
    new.id,
    coalesce(nullif(btrim(left(btrim(new.raw_user_meta_data ->> 'name'), 40)), ''), 'Reader')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();


-- Create a club, or join one with a code --------------------------------

-- The clubs I am in. Used by the access rules below.
create function private.my_club_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select club_id from public.members where user_id = (select auth.uid());
$$;

-- Six characters, without the easy-to-mix-up I, O, 0 and 1.
create function private.new_invite_code()
returns text
language sql
volatile
set search_path = ''
as $$
  with random as (select uuid_send(gen_random_uuid()) as bytes)
  select string_agg(
    substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', get_byte(bytes, i) % 32 + 1, 1), '' order by i
  )
  from random, generate_series(0, 5) as i;
$$;

create function private.create_club(p_name text, p_book_title text, p_gutenberg_id integer)
returns public.clubs
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  club public.clubs;
begin
  if me is null then
    raise exception 'not_signed_in';
  end if;

  -- Try again in the rare case that the code is already taken.
  loop
    insert into public.clubs (name, book_title, gutenberg_id, invite_code, created_by)
    values (btrim(p_name), btrim(p_book_title), p_gutenberg_id, private.new_invite_code(), me)
    on conflict (invite_code) do nothing
    returning * into club;
    exit when found;
  end loop;

  insert into public.members (club_id, user_id) values (club.id, me);
  return club;
end;
$$;

create function private.join_club(p_code text)
returns public.clubs
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  club public.clubs;
begin
  if me is null then
    raise exception 'not_signed_in';
  end if;

  select * into club from public.clubs where invite_code = upper(btrim(p_code));
  if not found then
    raise exception 'club_not_found';
  end if;

  insert into public.members (club_id, user_id) values (club.id, me)
  on conflict (club_id, user_id) do nothing;
  return club;
end;
$$;

-- The two functions the app calls. They only pass the call on to "private".
create function public.create_club(club_name text, book_title text, gutenberg_id integer default null)
returns public.clubs
language sql
security invoker
set search_path = ''
as $$
  select * from private.create_club(create_club.club_name, create_club.book_title, create_club.gutenberg_id);
$$;

create function public.join_club(code text)
returns public.clubs
language sql
security invoker
set search_path = ''
as $$
  select * from private.join_club(join_club.code);
$$;

revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function
  private.my_club_ids(),
  private.create_club(text, text, integer),
  private.join_club(text)
to authenticated;

revoke execute on function
  public.create_club(text, text, integer),
  public.join_club(text)
from public, anon;
grant execute on function
  public.create_club(text, text, integer),
  public.join_club(text)
to authenticated;


-- What the app may touch -------------------------------------------------
-- AI messages and recaps are written only by our server.

revoke all on public.profiles, public.clubs, public.members, public.messages, public.recaps
  from anon, authenticated;

grant select on public.profiles, public.clubs, public.members, public.messages, public.recaps
  to authenticated;
grant update (name) on public.profiles to authenticated;
grant update (current_chapter) on public.members to authenticated;
grant insert (club_id, body, chapter) on public.messages to authenticated;

grant select, insert, update, delete
  on public.profiles, public.clubs, public.members, public.messages, public.recaps
  to service_role;


-- Which rows each person can see ------------------------------------------

alter table public.profiles enable row level security;
alter table public.clubs enable row level security;
alter table public.members enable row level security;
alter table public.messages enable row level security;
alter table public.recaps enable row level security;

create policy "See yourself and people in your clubs" on public.profiles
  for select to authenticated
  using (
    id = (select auth.uid())
    or id in (
      select m.user_id from public.members m
      where m.club_id in (select private.my_club_ids())
    )
  );

create policy "Change your own name" on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

create policy "See your clubs" on public.clubs
  for select to authenticated
  using (id in (select private.my_club_ids()));

create policy "See members of your clubs" on public.members
  for select to authenticated
  using (club_id in (select private.my_club_ids()));

create policy "Update your own progress" on public.members
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- No spoilers: a message shows only once you have reached its chapter.
create policy "See messages up to your chapter" on public.messages
  for select to authenticated
  using (
    sender_id = (select auth.uid())
    or exists (
      select 1 from public.members m
      where m.club_id = messages.club_id
        and m.user_id = (select auth.uid())
        and m.current_chapter >= messages.chapter
    )
  );

create policy "Post in your clubs, up to your chapter" on public.messages
  for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and ai_member is null
    and exists (
      select 1 from public.members m
      where m.club_id = messages.club_id
        and m.user_id = (select auth.uid())
        and m.current_chapter >= messages.chapter
    )
  );

create policy "See recaps of your clubs" on public.recaps
  for select to authenticated
  using (club_id in (select private.my_club_ids()));


-- Live chat and live progress ----------------------------------------------

alter publication supabase_realtime add table public.messages, public.members;
