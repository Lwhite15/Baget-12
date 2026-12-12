-- A scout's hunt runs only once at a time. A brand-new scout was getting hunted twice: the app starts its first hunt
-- (pull-to-refresh path) while the 5-minute scheduler, seeing a scout that has never hunted, claimed it too. The extra
-- run used up a Free person's daily allowance, so on their second day the scouts sat out the whole morning window.
-- Now the app's hunts claim the scout as well (sweep handler), and the pull-to-refresh path skips a scout whose
-- claimed hunt is still running (claimed in the last 10 minutes and not finished since). The finds from that hunt
-- land either way, so nothing is lost.
create or replace function public.sweep_candidates(p_limit int default 20, p_daily_cap int default 30,
                                                   p_user uuid default null, p_agent uuid default null)
returns setof jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(a) || jsonb_build_object('tz', p.tz, 'settings', p.settings, 'handle', p.handle, 'display_name', p.display_name, 'pro', pro.v,
           'runs_today', (select count(*) from public.sweep_runs r where r.user_id = a.user_id and r.created_at > now() - interval '24 hours' and r.error is null))
    from public.agents a
    join public.profiles p on p.id = a.user_id
    cross join lateral (select public.is_pro(p.id) as v) pro
   where not a.paused
     -- A scheduled hunt already handed out in the last 10 minutes is still running.
     and (p_user is not null or coalesce(a.sweep_claimed_at, 'epoch') < now() - interval '10 minutes')
     -- Pull to refresh: a hunt for this scout that started in the last 10 minutes and hasn't finished is still going.
     and (p_user is null or coalesce(a.sweep_claimed_at, 'epoch') < now() - interval '10 minutes'
          or a.sweep_claimed_at <= coalesce(a.last_swept_at, 'epoch'))
     and (p_user is null or a.user_id = p_user)
     and (p_agent is null or a.id = p_agent)
     -- Only the plan's number of scouts hunt (the earliest ones that are on).
     and (select count(*) from public.agents x where x.user_id = a.user_id and not x.paused and x.created_at < a.created_at) < public.scout_limit(p.id)
     -- Free: inside the daily window. A brand-new scout always gets its first hunt.
     and (pro.v or a.last_swept_at is null or public.in_hunt_window(p.tz, p.settings))
     -- Daily cap on successful hunts: Free 3 (two scouts plus a first hunt), Pro 24, owner accounts the server cap.
     and (select count(*) from public.sweep_runs r where r.user_id = a.user_id and r.created_at > now() - interval '24 hours' and r.error is null)
         < case when p.plan = 'comp' then p_daily_cap when pro.v then least(p_daily_cap, 24) else 3 end
     -- Scheduled hunts follow how recently they opened Baget: as usual for 3 days, then once a day, then rest after 10.
     -- Opening the app again brings them straight back (this check looks at the latest open every time).
     and (p_user is not null or public.hunt_pace(p.id) = 'active'
          or (public.hunt_pace(p.id) = 'slow' and coalesce(a.last_swept_at, 'epoch') < now() - interval '20 hours'))
     and (
       -- manual (pull to refresh): Free only if this scout hasn't hunted today; Pro at most every 2 hours per scout
       (p_user is not null and coalesce(a.last_swept_at, 'epoch') < now() - case when pro.v then interval '2 hours' else interval '20 hours' end)
       or
       -- scheduled: Free once a day (in the window); Pro every 6 hours or the owner's longer interval
       (p_user is null and coalesce(a.last_swept_at, 'epoch') <
          now() - make_interval(mins => case when pro.v then greatest(360, coalesce((p.settings ->> 'sweepMinutes')::int, 360)) else 1200 end))
     )
   order by a.last_swept_at nulls first
   limit p_limit
$$;
revoke all on function public.sweep_candidates(int, int, uuid, uuid) from public, anon, authenticated;
grant execute on function public.sweep_candidates(int, int, uuid, uuid) to service_role;
