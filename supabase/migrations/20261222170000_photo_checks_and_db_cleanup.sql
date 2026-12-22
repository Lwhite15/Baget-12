-- Server fixes from the Dec 22 audit, part 4.
-- * Photo checks (an AI look at each product's photos) were the largest AI cost: 3,546 a week, most for products
--   nobody ever saw. Sweeps now check only what becomes a find; the retry job only products someone has as an open
--   find from the last week (this function).
-- * Database cleanup from the Supabase advisors: indexes for 4 foreign keys, a primary key for the request log, and
--   two security rules that re-checked the user on every row. The "unused" indexes cover foreign keys and stay; the
--   admin functions stay callable (the app's admin screens use them) and keep refusing anyone not on the admin list.

create or replace function public.listings_needing_photos(p_limit int default 48) returns uuid[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(id), '{}') from (
    select distinct l.id, l.first_seen_at from public.finds f join public.listings l on l.id = f.listing_id
     where f.status in ('open', 'liked') and f.created_at > now() - interval '7 days'
       and l.image_url is null and l.url is not null
       and (l.image_checked_at is null
            or (l.first_seen_at > now() - interval '3 days' and l.image_checked_at < now() - interval '1 day')
            or (l.first_seen_at > now() - interval '30 days' and l.image_checked_at < now() - interval '7 days'))
     order by l.first_seen_at desc
     limit greatest(1, least(coalesce(p_limit, 48), 200))
  ) x
$$;
revoke all on function public.listings_needing_photos(int) from public, anon, authenticated;
grant execute on function public.listings_needing_photos(int) to service_role;

create index if not exists user_blocks_blocked_idx on public.user_blocks (blocked);
create index if not exists user_reports_reported_idx on public.user_reports (reported);
create index if not exists user_reports_reporter_idx on public.user_reports (reporter);
create index if not exists user_reports_suggestion_idx on public.user_reports (suggestion_id);

-- The request log (rate limits) gets a primary key.
alter table public.api_hits add column if not exists id bigint generated always as identity;
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.api_hits'::regclass and contype = 'p') then
    alter table public.api_hits add primary key (id);
  end if;
end $$;

-- Rules that called auth.uid() once per row: once per query instead.
alter policy user_rings_own on public.user_rings using (user_id = (select auth.uid()));
alter policy user_blocks_own on public.user_blocks using (blocker = (select auth.uid()));
