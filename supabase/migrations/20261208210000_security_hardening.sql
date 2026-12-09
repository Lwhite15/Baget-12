-- Security hardening after an audit against common attacks on app backends.

-- 1. "Swap the ID": are_friends(a, b) could be called by anyone signed in with any two account ids, which revealed who
--    is friends with whom. Every real caller passes its own id first, so only answer for the caller's own friendships.
--    Server-side callers (no signed-in user) keep working.
create or replace function public.are_friends(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select (auth.uid() is null or auth.uid() in (a, b))
     and exists (
       select 1 from public.friendships
        where status = 'accepted'
          and ((requester = a and addressee = b) or (requester = b and addressee = a))
     )
$$;

-- display_label(id) returned anyone's name for any account id. Only the notification trigger uses it.
revoke all on function public.display_label(uuid) from public, anon, authenticated;

-- A release reminder could point at someone else's find. Only keep the find if it's yours.
create or replace function public.set_release_reminder(p_listing uuid, p_find uuid default null,
                                                       p_offset_minutes int default null, p_remind_at timestamptz default null)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); drop_at timestamptz; at timestamptz; f uuid;
begin
  if uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select id into f from public.finds where id = p_find and user_id = uid;
  select l.drop_at into drop_at from public.listings l where l.id = p_listing;
  if p_offset_minutes is not null then
    if drop_at is null then raise exception 'no release date for this product yet' using errcode = '22023'; end if;
    at := drop_at - make_interval(mins => greatest(0, least(p_offset_minutes, 43200)));
  else
    at := p_remind_at;
  end if;
  if at is null then raise exception 'pick when to be reminded' using errcode = '22023'; end if;
  if at < now() - interval '1 minute' then raise exception 'that time has already passed' using errcode = '22023'; end if;
  if at > now() + interval '2 years' then raise exception 'pick a time in the next two years' using errcode = '22023'; end if;
  insert into public.release_reminders (user_id, listing_id, find_id, offset_minutes, remind_at)
    values (uid, p_listing, f, case when p_offset_minutes is null then null else greatest(0, least(p_offset_minutes, 43200)) end, at)
  on conflict (user_id, listing_id) do update
    set find_id = excluded.find_id, offset_minutes = excluded.offset_minutes, remind_at = excluded.remind_at, sent_at = null;
  return at;
end $$;

-- 9. "Read the whole database": blocks and reports are only ever written through block_user / report_user, but the
--    tables still carried every privilege (including TRUNCATE, which skips row security) for the app's roles.
revoke all on public.user_blocks, public.user_reports from anon, authenticated;
grant select on public.user_blocks, public.user_reports to authenticated;   -- row security still limits what's seen

-- 11. "Spam the signup": a flood of throwaway accounts could each spend the daily Claude allowance.
--   a) Brand-new accounts (under a day old) get a quarter of the daily allowance on each AI feature.
--   b) Each AI feature has an all-accounts daily ceiling, far above real use, so a bot farm can't run up the bill.
create index if not exists api_hits_fn_at on public.api_hits (fn, at desc);

create or replace function public.take_quota(p_user uuid, p_fn text, p_per_hour int, p_per_day int)
returns text language plpgsql security definer set search_path = public as $$
declare h int; d int; day_cap int := p_per_day; everyone int;
  ceiling int := case p_fn when 'chat' then 4000 when 'hunt' then 1000 when 'read-photo' then 1000 when 'check' then 8000 else null end;
begin
  if exists (select 1 from public.profiles where id = p_user and created_at > now() - interval '1 day') then
    day_cap := greatest(1, p_per_day / 4);
  end if;
  perform pg_advisory_xact_lock(hashtext(p_user::text || p_fn));
  select count(*) filter (where at > now() - interval '1 hour'), count(*) into h, d
    from public.api_hits where user_id = p_user and fn = p_fn and at > now() - interval '24 hours';
  if h >= p_per_hour then return 'hour'; end if;
  if d >= day_cap then return 'day'; end if;
  if ceiling is not null then
    select count(*) into everyone from public.api_hits where fn = p_fn and at > now() - interval '24 hours';
    if everyone >= ceiling then return 'busy'; end if;
  end if;
  insert into public.api_hits (user_id, fn) values (p_user, p_fn);
  delete from public.api_hits where user_id = p_user and fn = p_fn and at < now() - interval '2 days';
  return 'ok';
end $$;
revoke all on function public.take_quota(uuid, text, int, int) from public, anon, authenticated;
grant execute on function public.take_quota(uuid, text, int, int) to service_role;

--   c) Sign-ups are capped at 200 an hour across the app (the most ever seen is a handful), so a script can't mint
--      thousands of accounts. Raising here makes the sign-up itself fail.
create index if not exists profiles_created_at on public.profiles (created_at);
create or replace function public.limit_signups() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.profiles where created_at > now() - interval '1 hour') >= 200 then
    raise exception 'Too many new accounts right now. Try again in a little while.' using errcode = '54000';
  end if;
  return new;
end $$;
revoke all on function public.limit_signups() from public, anon, authenticated;
drop trigger if exists limit_signups on public.profiles;
create trigger limit_signups before insert on public.profiles for each row execute function public.limit_signups();

--   d) Anonymous analytics: one install can send at most 600 events in 10 minutes, and the whole app at most 5,000 a
--      minute. Extra events are dropped quietly (the app never retries a dropped batch).
create index if not exists events_received_at on public.events (received_at);
create or replace function public.limit_events() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.events where install_id = new.install_id and occurred_at > now() - interval '30 days'
        and received_at > now() - interval '10 minutes') >= 600
     or (select count(*) from public.events where received_at > now() - interval '1 minute') >= 5000 then
    return null;
  end if;
  return new;
end $$;
revoke all on function public.limit_events() from public, anon, authenticated;
drop trigger if exists limit_events on public.events;
create trigger limit_events before insert on public.events for each row execute function public.limit_events();
