-- "Leaving tomorrow": unsaved finds leave after 3 days, so once every few days people get one heads-up about the picks
-- that are about to go, led by the best one. The push function decides when (6 PM local, not if they opened Baget today,
-- at most every 3 days); this says what's leaving.
alter table public.profiles add column if not exists last_leaving_on date;

create or replace function public.leaving_picks(p_user uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  with gone as (
    select f.id, f.score, l.title, a.name as scout
      from public.finds f
      join public.listings l on l.id = f.listing_id
      left join public.agents a on a.id = f.agent_id
     where f.user_id = p_user and f.status = 'open' and not coalesce(f.watching, false)
       and f.created_at < now() - interval '2 days' and f.created_at >= now() - interval '3 days'
       and not (l.drop_at is not null and l.drop_at > now())
       and coalesce(l.image_url, '') <> '' and not coalesce(l.sold_out, false)
       and not exists (select 1 from public.release_reminders r where r.user_id = f.user_id and r.listing_id = f.listing_id)
  )
  select case when count(*) = 0 then null else jsonb_build_object(
    'n', count(*),
    'find_id', (select id from gone order by score desc, id limit 1),
    'title', (select title from gone order by score desc, id limit 1),
    'scout', (select scout from gone order by score desc, id limit 1)) end
    from gone
$$;
revoke all on function public.leaving_picks(uuid) from public, anon, authenticated;
grant execute on function public.leaving_picks(uuid) to service_role;
