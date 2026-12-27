-- Ready for a crowd.
-- 1. For You is built once and reused for 10 minutes per person (it took ~2 s of database time on every open).
-- 2. Scheduled hunts start a few every minute instead of 4 every 5 minutes: 3.75x the capacity with no more running at once.

-- ── For You ──
-- The ranking itself is unchanged; it's now for_you_build. To change the ranking, replace for_you_build, never for_you.
alter function public.for_you(int) rename to for_you_build;
revoke all on function public.for_you_build(int) from public, anon, authenticated;

create table if not exists public.for_you_cache (
  user_id uuid not null references public.profiles(id) on delete cascade,
  lim int not null,
  stamp text not null,
  rows jsonb not null,
  built_at timestamptz not null default now(),
  primary key (user_id, lim)
);
alter table public.for_you_cache enable row level security;
revoke all on public.for_you_cache from anon, authenticated;
create index if not exists for_you_cache_built_idx on public.for_you_cache (built_at);

create or replace function public.for_you(p_limit integer default 24)
returns setof jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  l int := greatest(1, least(coalesce(p_limit, 24), 200));
  keep interval := make_interval(mins => coalesce(nullif(current_setting('baget.for_you_minutes', true), '')::int, 10));
  st text;
  c jsonb;
  built int;
  out jsonb;
begin
  if uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  -- What they told their scouts, and the day (the order is reshuffled daily). Any change builds a fresh feed at once.
  select md5(coalesce(string_agg(concat_ws('|', a.id, a.mission_category, a.mission_custom, a.keywords, a.traits, a.makers, a.creators, a.size, a.price_note, a.paused, a.focus, a.loves), ';' order by a.id), '')
             || coalesce((select p.settings ->> 'department' from public.profiles p where p.id = uid), '') || current_date::text)
    into st from public.agents a where a.user_id = uid;
  select x.rows into c from public.for_you_cache x where x.user_id = uid and x.lim = l and x.stamp = st and x.built_at > clock_timestamp() - keep;
  if c is not null then
    built := jsonb_array_length(c);
    -- Anything they've since liked, passed on or cleared is gone, as if just built.
    select coalesce(jsonb_agg(r.v order by r.n), '[]'::jsonb) into out
      from jsonb_array_elements(c) with ordinality r(v, n)
     where not exists (select 1 from public.feed_reactions fr where fr.user_id = uid and fr.action in ('dismiss', 'like')
                         and fr.listing_id = (r.v -> 'listing' ->> 'id')::uuid)
       and case when r.v ->> 'kind' = 'yours'
             then exists (select 1 from public.finds f where f.user_id = uid and f.status in ('open', 'liked') and f.listing_id = (r.v -> 'listing' ->> 'id')::uuid)
             else not exists (select 1 from public.finds f where f.user_id = uid and f.listing_id = (r.v -> 'listing' ->> 'id')::uuid) end;
    -- Mostly used up (or nothing was there): build again.
    if built > 0 and jsonb_array_length(out) * 4 >= built * 3 then
      return query select v from jsonb_array_elements(out) v;
      return;
    end if;
  end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into out from public.for_you_build(l) x;
  if keep > interval '0' and jsonb_array_length(out) > 0 then
    insert into public.for_you_cache as k (user_id, lim, stamp, rows, built_at) values (uid, l, st, out, clock_timestamp())
      on conflict (user_id, lim) do update set stamp = excluded.stamp, rows = excluded.rows, built_at = excluded.built_at;
    delete from public.for_you_cache where built_at < clock_timestamp() - interval '1 day';
  end if;
  return query select v from jsonb_array_elements(out) v;
end $$;
revoke all on function public.for_you(int) from public, anon;
grant execute on function public.for_you(int) to authenticated, service_role;

-- ── Hunts ──
-- Never more than 6 scheduled hunts going at once, whatever the batch: hunts can share one worker's CPU allowance.
create or replace function public.claim_sweeps(p_limit int default 20, p_daily_cap int default 30)
returns setof jsonb language plpgsql security definer set search_path = public as $$
declare c jsonb; room int;
begin
  select 6 - count(*) into room from public.agents
   where sweep_claimed_at > now() - interval '3 minutes' and sweep_claimed_at > coalesce(last_swept_at, 'epoch');
  if room <= 0 then return; end if;
  for c in select * from public.sweep_candidates(greatest(1, least(p_limit, room)), p_daily_cap, null, null) loop
    update public.agents set sweep_claimed_at = now() where id = (c ->> 'id')::uuid;
    return next c;
  end loop;
end $$;
revoke all on function public.claim_sweeps(int, int) from public, anon, authenticated;
grant execute on function public.claim_sweeps(int, int) to service_role;

-- Every minute (was every 5): the live job, and the setup function so it stays that way.
do $$
declare def text;
begin
  def := pg_get_functiondef('public.configure_scheduler(text, text)'::regprocedure);
  if position('''baget-sweep'', ''*/5 * * * *''' in def) = 0 then raise exception 'baget-sweep schedule not found'; end if;
  execute replace(def, '''baget-sweep'', ''*/5 * * * *''', '''baget-sweep'', ''* * * * *''');
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $q$ select cron.alter_job(jobid, schedule := '* * * * *') from cron.job where jobname = 'baget-sweep' $q$;
  end if;
end $$;

