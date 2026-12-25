-- Daily limits for AI questions, so nobody can use up the Sarvam credits.
-- Only our server (service_role) can read or change this.

create table private.ai_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null, -- the day in India
  kind text not null check (kind in ('ask', 'translate')),
  used integer not null default 0 check (used >= 0),
  primary key (user_id, day, kind)
);

-- For the daily total of the whole app.
create index ai_usage_day_kind_idx on private.ai_usage (day, kind);

alter table private.ai_usage enable row level security; -- no policies: nobody but the server
revoke all on private.ai_usage from public, anon, authenticated;
grant select, insert, update on private.ai_usage to service_role;

-- Counts one use and returns 'ok', or returns which limit is reached.
create function public.take_ai_use(for_user uuid, use_kind text, user_limit integer, app_limit integer)
returns text
language plpgsql
security invoker
set search_path = ''
as $$
declare
  today date := (now() at time zone 'Asia/Kolkata')::date;
  app_used bigint;
  user_used bigint;
begin
  -- One at a time, so two calls can't both take the last one.
  perform pg_advisory_xact_lock(hashtext('ai_usage'));

  select coalesce(sum(used), 0), coalesce(sum(used) filter (where user_id = for_user), 0)
  into app_used, user_used
  from private.ai_usage
  where day = today and kind = use_kind;

  if user_used >= user_limit then
    return 'user_limit';
  end if;
  if app_used >= app_limit then
    return 'app_limit';
  end if;

  insert into private.ai_usage as u (user_id, day, kind, used)
  values (for_user, today, use_kind, 1)
  on conflict (user_id, day, kind) do update set used = u.used + 1;
  return 'ok';
end;
$$;

-- People can't call this. If they could, one person could use up everyone's total.
revoke execute on function public.take_ai_use(uuid, text, integer, integer)
  from public, anon, authenticated;
grant execute on function public.take_ai_use(uuid, text, integer, integer) to service_role;
