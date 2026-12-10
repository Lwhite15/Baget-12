-- Unsaved finds now stay a week (was 3 days), so Today and Finds have more to browse. The archive runs from the sweep
-- with p_days 7; "Leaving tomorrow" now looks at finds 6-7 days old to match.
create or replace function public.leaving_picks(p_user uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  with gone as (
    select f.id, f.score, l.title, a.name as scout
      from public.finds f
      join public.listings l on l.id = f.listing_id
      left join public.agents a on a.id = f.agent_id
     where f.user_id = p_user and f.status = 'open' and not coalesce(f.watching, false)
       and f.created_at < now() - interval '6 days' and f.created_at >= now() - interval '7 days'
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
