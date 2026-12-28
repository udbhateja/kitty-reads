-- Ticket 3.7: 'find_chapters' is a new kind of AI use. When the app's own rules aren't sure
-- which contents entries are a book's chapters, find-chapters asks Sarvam once for that book.
-- It has its own limit in `_shared/server.ts`.

alter table private.ai_usage
  drop constraint ai_usage_kind_check,
  add constraint ai_usage_kind_check check (kind in ('ask', 'translate', 'hear', 'speak', 'recap', 'translate_line', 'read_page', 'find_chapters'));

-- Sarvam's checked answer for a Gutenberg book, so the next reader of the same book gets it
-- with no AI use. Only contents entries and chapter names, never the book's text, and nothing
-- about who asked. A reader's own books are never kept here.
create table private.chapter_plans (
  book_id text not null check (book_id ~ '^gutenberg-[0-9]+$'),
  contents_key text not null, -- sha-256 of the contents entries that were sent
  chapters jsonb not null, -- [{ "id": entry id, "name": text }]
  created_at timestamptz not null default now(),
  primary key (book_id, contents_key)
);

alter table private.chapter_plans enable row level security; -- no policies: nobody but the server
revoke all on private.chapter_plans from public, anon, authenticated;
grant select, insert on private.chapter_plans to service_role;

-- The saved answer for these contents, or null.
create function public.saved_chapter_plan(for_book text, for_contents text)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select chapters from private.chapter_plans where book_id = for_book and contents_key = for_contents;
$$;

-- Keeps an answer. A second answer for the same contents leaves the first.
create function public.save_chapter_plan(for_book text, for_contents text, found jsonb)
returns void
language sql
security invoker
set search_path = ''
as $$
  insert into private.chapter_plans (book_id, contents_key, chapters)
  values (for_book, for_contents, found)
  on conflict (book_id, contents_key) do nothing;
$$;

revoke execute on function public.saved_chapter_plan(text, text) from public, anon, authenticated;
revoke execute on function public.save_chapter_plan(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.saved_chapter_plan(text, text) to service_role;
grant execute on function public.save_chapter_plan(text, text, jsonb) to service_role;
