-- The website's weekly list: at most 2 products per brand in a category (one fragrance house had 5 of 10), and kids'
-- and infant sizes go after adult ones.
create or replace function public.weekly_found(p_days int default 7, p_per int default 10)
returns jsonb language sql stable security definer set search_path = public as $$
  with recent as (
    select f.listing_id, f.user_id, f.status, f.score from public.finds f
     where f.created_at > now() - make_interval(days => greatest(1, least(coalesce(p_days, 7), 31))) and f.agent_id is not null
  ),
  items as (
    select l.id, l.title, l.brand, l.brand_k, l.category, l.price, l.currency, public.host_of(l.url) as store, l.first_seen_at,
           -- Kids' and infant sizes go last (GS, PS, TD, INF, "kids", "toddler").
           lower(l.title) ~ '\y(gs|ps|td|inf|kids?|toddler|infant|baby|youth|boys|girls)\y' as kids,
           l.brand_k || '|' || array_to_string(array(select distinct w from unnest(l.title_w) w order by w), ' ') as pk,
           count(distinct r.user_id) as people,
           count(*) filter (where r.status in ('liked', 'acquired')) as likes,
           max(r.score) as best
      from recent r join public.listings l on l.id = r.listing_id
     where l.url is not null and l.title <> ''
       and l.category in ('sneakers', 'apparel', 'fragrance', 'watches', 'accessories', 'furniture', 'collectibles')
       and not coalesce(l.sold_out, false)
       and not (l.tags && array['intel', 'search'])
       and not public.is_adult(l.title || ' ' || coalesce(l.brand, ''))
       and not (lower(l.title || ' ' || coalesce(l.brand, '')) ~ '\y(guns?|firearms?|rifles?|pistols?|handguns?|shotguns?|suppressors?|silencers?|ammo|ammunition|9mm|holsters?|ar-?15|glock|caliber|cbd|thc|vapes?|vaping|nicotine|cannabis|kratom)\y')
     group by l.id
  ),
  -- Only categories where at least 3 different people's scouts found things this week.
  open_cats as (
    select l.category from recent r join public.listings l on l.id = r.listing_id
     group by l.category having count(distinct r.user_id) >= 3
  ),
  one as (   -- one listing per product (the same thing from two stores shows once)
    select distinct on (pk) * from items where category in (select category from open_cats)
     order by pk, likes desc, people desc, best desc nulls last
  ),
  -- At most 2 per brand in a category, so one house can't fill a list.
  capped as (
    select o.* from (select o.*, row_number() over (partition by o.category, o.brand_k order by o.kids, o.likes desc, o.people desc, o.best desc nulls last) as rb
                       from one o) o
     where o.rb <= 2 or o.brand_k = ''
  ),
  ranked as (
    select o.*, row_number() over (partition by o.category order by o.kids, o.likes desc, o.people desc, o.best desc nulls last, o.first_seen_at desc) as r
      from capped o
  )
  select jsonb_build_object(
    'generated_at', now(),
    'days', greatest(1, least(coalesce(p_days, 7), 31)),
    'categories', coalesce((
      select jsonb_agg(jsonb_build_object('category', c.category, 'items', c.items) order by c.n desc)
        from (select category, count(*) as n,
                     jsonb_agg(jsonb_build_object('id', id, 'title', title, 'brand', brand, 'store', store,
                                                  'price', price, 'currency', currency) order by r) as items
                from ranked where r <= greatest(1, least(coalesce(p_per, 10), 30)) group by category) c), '[]'::jsonb))
$$;
revoke all on function public.weekly_found(int, int) from public, anon, authenticated;
grant execute on function public.weekly_found(int, int) to service_role;
