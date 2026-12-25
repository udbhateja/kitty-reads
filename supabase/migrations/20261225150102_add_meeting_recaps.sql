-- Meeting recaps: a club's recording becomes a transcript with speakers kept apart, then a short recap.
-- 'recap' is a new kind of AI use: 1 a day per person, separate from the 50 questions.
-- Only our server (service_role) can change any of this. Club members can read their club's recaps, as before.

alter table private.ai_usage
  drop constraint ai_usage_kind_check,
  add constraint ai_usage_kind_check check (kind in ('ask', 'translate', 'hear', 'speak', 'recap'));

-- A recap's chapter: the furthest chapter of the friends who spoke. A friend who is behind gets a warning.
-- Recaps are still written only by our server, and members of the club can read them (no change there).
alter table public.recaps add column chapter integer not null check (chapter >= 1);

-- One meeting on its way to a recap. The audio is never stored here, only what Sarvam heard.
create table private.meetings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null default (now() at time zone 'Asia/Kolkata')::date, -- the day its recap use was counted
  seconds integer not null check (seconds > 0), -- how long the recording is
  job_id text, -- Sarvam's batch job
  state text not null default 'hearing' check (state in ('hearing', 'heard', 'done', 'failed')),
  lines jsonb, -- the transcript, once heard. Cleared when the recap is done.
  language text, -- the language Sarvam heard most
  recap jsonb, -- the finished recap, so the app can fetch it again
  recap_tries smallint not null default 0,
  checked_at timestamptz, -- when we last asked Sarvam how the job is going
  created_at timestamptz not null default now()
);

create index meetings_user_id_idx on private.meetings (user_id);

alter table private.meetings enable row level security; -- no policies: nobody but the server
revoke all on private.meetings from public, anon, authenticated;
grant select, insert, update, delete on private.meetings to service_role;


-- A new meeting, after its recap use is counted. Old meetings of this person go.
create function public.start_meeting(for_user uuid, audio_seconds integer)
returns uuid
language sql
security invoker
set search_path = ''
as $$
  delete from private.meetings where user_id = for_user and created_at < now() - interval '2 days';
  insert into private.meetings (user_id, seconds) values (for_user, audio_seconds) returning id;
$$;

create function public.set_meeting_job(meeting_id uuid, sarvam_job text)
returns void
language sql
security invoker
set search_path = ''
as $$
  update private.meetings set job_id = sarvam_job where id = meeting_id;
$$;

-- The meeting, if it is this person's. check_now is true at most once every 8 seconds
-- while Sarvam is still hearing it, so the app's polling can't use up Sarvam's rate limit.
create function public.check_meeting(for_user uuid, meeting_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  meeting private.meetings;
  check_now boolean := false;
begin
  select * into meeting from private.meetings where id = meeting_id and user_id = for_user for update;
  if not found then
    return null;
  end if;
  if meeting.state = 'hearing' and meeting.job_id is not null
     and (meeting.checked_at is null or meeting.checked_at < now() - interval '8 seconds') then
    update private.meetings set checked_at = now() where id = meeting_id;
    check_now := true;
  end if;
  return jsonb_build_object(
    'state', meeting.state,
    'jobId', meeting.job_id,
    'seconds', meeting.seconds,
    'lines', meeting.lines,
    'language', meeting.language,
    'recap', meeting.recap,
    'recapTries', meeting.recap_tries,
    'createdAt', meeting.created_at,
    'checkNow', check_now
  );
end;
$$;

create function public.meeting_heard(meeting_id uuid, heard_lines jsonb, heard_language text)
returns void
language sql
security invoker
set search_path = ''
as $$
  update private.meetings set state = 'heard', lines = heard_lines, language = heard_language
  where id = meeting_id and state = 'hearing';
$$;

-- The recap is ready: save it for the club, keep a copy for the app to fetch again, forget the transcript.
-- Returns the new recap's id, or null when the meeting was not waiting for its recap.
create function public.meeting_done(meeting_id uuid, club uuid, meeting_chapter integer, made_recap jsonb)
returns bigint
language plpgsql
security invoker
set search_path = ''
as $$
declare
  meeting private.meetings;
  recap_id bigint;
begin
  select * into meeting from private.meetings where id = meeting_id and state = 'heard' for update;
  if not found then
    return null;
  end if;
  if not exists (select 1 from public.members where club_id = club and user_id = meeting.user_id) then
    raise exception 'not_a_member';
  end if;

  insert into public.recaps (club_id, chapter, summary, speaker_lines)
  values (club, meeting_chapter, made_recap ->> 'summary', made_recap -> 'people')
  returning id into recap_id;

  update private.meetings
  set state = 'done', recap = made_recap || jsonb_build_object('recapId', recap_id), lines = null
  where id = meeting_id;
  return recap_id;
end;
$$;

-- A meeting that failed for good. Its recap use is given back, once.
create function public.fail_meeting(meeting_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  meeting private.meetings;
begin
  update private.meetings set state = 'failed', lines = null
  where id = meeting_id and state in ('hearing', 'heard')
  returning * into meeting;
  if found then
    update private.ai_usage set used = used - 1
    where user_id = meeting.user_id and day = meeting.day and kind = 'recap' and used > 0;
  end if;
end;
$$;

-- A summary that failed. After 3 tries the meeting fails for good. Returns the tries so far.
create function public.recap_failed(meeting_id uuid)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  tries integer;
begin
  update private.meetings set recap_tries = recap_tries + 1
  where id = meeting_id and state = 'heard'
  returning recap_tries into tries;
  if tries >= 3 then
    perform public.fail_meeting(meeting_id);
  end if;
  return coalesce(tries, 0);
end;
$$;

-- People can't call these. Only our server can.
revoke execute on function
  public.start_meeting(uuid, integer),
  public.set_meeting_job(uuid, text),
  public.check_meeting(uuid, uuid),
  public.meeting_heard(uuid, jsonb, text),
  public.meeting_done(uuid, uuid, integer, jsonb),
  public.fail_meeting(uuid),
  public.recap_failed(uuid)
  from public, anon, authenticated;
grant execute on function
  public.start_meeting(uuid, integer),
  public.set_meeting_job(uuid, text),
  public.check_meeting(uuid, uuid),
  public.meeting_heard(uuid, jsonb, text),
  public.meeting_done(uuid, uuid, integer, jsonb),
  public.fail_meeting(uuid),
  public.recap_failed(uuid)
  to service_role;
