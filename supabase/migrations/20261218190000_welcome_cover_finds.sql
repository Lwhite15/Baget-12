-- First screen of the app (Dec 18): the welcome screen cycles through recent finds like a magazine cover, before
-- anyone signs in. public.cover_finds feeds it through the public `found` function (?kind=cover).
--
-- Also: gun accessories (Magpul stocks, weapon lights, rail grips) were getting through the old word list, some filed
-- under furniture. One shared check now covers the website feeds and the cover.

create or replace function public.is_banned_goods(t text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select lower(coalesce(t, '')) ~ '\y(guns?|firearms?|rifles?|pistols?|handguns?|shotguns?|suppressors?|silencers?|ammo|ammunition|9mm|holsters?|ar-?15|ar-?10|glock|caliber|cbd|thc|vapes?|vaping|nicotine|cannabis|kratom|weapons?|weaponlights?|picatinny|m-?lok|handguards?|magpul|surefire|daniel defense|aimpoint|eotech|holosun|primary arms|tactical|knives|knife|pocketknifes?|pocketknives|switchblades?)\y'
$$;
revoke all on function public.is_banned_goods(text) from public, anon, authenticated;
grant execute on function public.is_banned_goods(text) to service_role;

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
       and not public.is_banned_goods(l.title || ' ' || coalesce(l.brand, ''))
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

create or replace function public.gift_guides(p_per int default 12)
returns jsonb language sql stable security definer set search_path = public as $$
  with recent as (
    select f.listing_id, f.user_id, f.agent_id, f.status, f.score from public.finds f
     where f.created_at > now() - interval '30 days' and f.agent_id is not null
  ),
  items as (
    select l.id, l.title, l.brand, l.category, l.price, public.host_of(l.url) as store, l.brand_k, l.about,
           l.brand_k || '|' || array_to_string(array(select distinct w from unnest(l.title_w) w order by w), ' ') as pk,
           array_agg(distinct r.user_id) as users,
           array_agg(distinct r.agent_id) as agents,
           count(*) filter (where r.status in ('liked', 'acquired')) as likes,
           max(r.score) as best
      from recent r join public.listings l on l.id = r.listing_id
     where l.url is not null and l.title <> ''
       and l.category in ('sneakers', 'apparel', 'fragrance', 'watches', 'accessories', 'furniture', 'collectibles')
       and not coalesce(l.sold_out, false)
       and not (l.tags && array['intel', 'search'])
       and l.title !~* '(\y(kids?|toddler|infant|baby|youth|gs|ps|td|grade school)\y|phero)'
       and not public.is_adult(l.title || ' ' || coalesce(l.brand, ''))
       and not public.is_banned_goods(l.title || ' ' || coalesce(l.brand, ''))
     group by l.id
  ),
  guides(key, ord) as (values ('sneakerheads', 1), ('fragrance-under-100', 2), ('under-50', 3), ('style', 4), ('watch-lovers', 5), ('home', 6)),
  matched as (
    select g.key, g.ord, i.* from items i join guides g on
      case g.key
        when 'sneakerheads' then i.category = 'sneakers'
        when 'fragrance-under-100' then i.category = 'fragrance' and i.price between 20 and 100
        when 'under-50' then i.category in ('apparel', 'fragrance', 'sneakers', 'accessories', 'collectibles') and i.price between 10 and 50
        when 'style' then i.category in ('apparel', 'accessories')
        when 'watch-lovers' then i.category = 'watches'
        when 'home' then i.category = 'furniture'
      end
  ),
  one as (select distinct on (key, pk) * from matched order by key, pk, likes desc, cardinality(users) desc, best desc nulls last),
  by_brand as (
    select o.*, row_number() over (partition by key, coalesce(nullif(brand_k, ''), id::text) order by likes desc, cardinality(users) desc, best desc nulls last) as b
      from one o
  ),
  ranked as (
    select x.*, row_number() over (partition by key order by likes desc, cardinality(users) desc, best desc nulls last) as r
      from by_brand x where b <= 2
  ),
  kept as (select * from ranked where r <= greatest(4, least(coalesce(p_per, 12), 24))),
  open_guides as (
    select key from kept k cross join lateral unnest(k.users) u group by key
    having count(distinct u) >= 3 and count(distinct k.id) >= 6
  ),
  -- What fed each guide: every candidate product, not just the ones shown.
  stats as (
    select m.key, count(distinct a) as scouts, count(distinct m.store) as stores, count(distinct m.pk) as products
      from matched m cross join lateral unnest(m.agents) a group by m.key
  )
  select jsonb_build_object(
    'generated_at', now(),
    'guides', coalesce((
      select jsonb_agg(jsonb_build_object('key', g.key, 'items', g.items, 'scouts', s.scouts, 'stores', s.stores, 'products', s.products)
                       order by g.ord)
        from (select key, min(ord) as ord,
                     jsonb_agg(jsonb_build_object('id', id, 'title', title, 'brand', brand, 'store', store,
                                                  'scouts', cardinality(agents), 'saves', likes,
                                                  'about', nullif(left(coalesce(about, ''), 220), '')) order by r) as items
                from kept where key in (select key from open_guides) group by key) g
        join stats s on s.key = g.key), '[]'::jsonb))
$$;

-- Up to p_n finds for the welcome screen. Product facts only (title, brand, store, photo, category, Baget's note),
-- never who found it. Something other people liked or several people's scouts found, from the last 30 days, with a
-- photo, in stock, page still up, and nothing kids', adult or banned. One per category first, sneakers last so the
-- screen stays broad; then a second from each category (not sneakers) if there's room. At most one per brand.
create or replace function public.cover_finds(p_n int default 8)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  with recent as (
    select f.listing_id, f.user_id, f.status, f.score from public.finds f
     where f.created_at > now() - interval '30 days' and f.agent_id is not null
  ),
  items as (
    select l.id, l.title, l.brand, l.category, public.host_of(l.url) as store, l.image_url, l.about,
           coalesce(nullif(l.brand_k, ''), l.id::text) as bk,
           count(*) filter (where r.status in ('liked', 'acquired')) as saves,
           count(distinct r.user_id) as users,
           max(r.score) as best
      from recent r join public.listings l on l.id = r.listing_id
     where l.url is not null and l.title <> '' and l.image_url like 'https://%'
       and coalesce(l.about, '') <> ''
       and l.category in ('fragrance', 'watches', 'apparel', 'furniture', 'collectibles', 'accessories', 'cars', 'sneakers')
       and not coalesce(l.sold_out, false) and l.page_gone_at is null
       and not (l.tags && array['intel', 'search'])
       and l.title !~* '(\y(kids?|toddler|infant|baby|youth|gs|ps|td|grade school)\y|phero)'
       and not public.is_adult(l.title || ' ' || coalesce(l.brand, ''))
       and not public.is_adult_host(l.url)
       and not public.is_banned_goods(l.title || ' ' || coalesce(l.brand, '') || ' ' || coalesce(l.about, ''))
     group by l.id
  ),
  good as (select * from items where saves >= 1 or users >= 2),
  one_brand as (
    select distinct on (bk) * from good order by bk, saves desc, users desc, best desc nulls last
  ),
  ranked as (
    select o.*, row_number() over (partition by category order by saves desc, users desc, best desc nulls last) as r
      from one_brand o
  ),
  picked as (
    select * from ranked where r = 1 or (r = 2 and category <> 'sneakers')
  )
  select jsonb_build_object('generated_at', now(), 'finds', coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'title', title, 'brand', brand, 'category', category, 'store', store,
                                        'image', image_url, 'note', left(about, 160))
                     order by r, (category = 'sneakers'), saves desc, users desc)
      from (select * from picked order by r, (category = 'sneakers'), saves desc, users desc
             limit greatest(1, least(coalesce(p_n, 8), 12))) p), '[]'::jsonb))
$$;
revoke all on function public.cover_finds(int) from public, anon, authenticated;
grant execute on function public.cover_finds(int) to service_role;
