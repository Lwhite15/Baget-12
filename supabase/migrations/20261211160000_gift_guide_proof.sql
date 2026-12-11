-- Gift guides show their first-hand proof: how many scouts, stores and products fed each guide, and for each pick how
-- many scouts found it, how many times it was saved, and Baget's own short note on the product. Counts only; no scout
-- missions or anything a person typed.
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
       and not (lower(l.title || ' ' || coalesce(l.brand, '')) ~ '\y(guns?|firearms?|rifles?|pistols?|handguns?|shotguns?|suppressors?|silencers?|ammo|ammunition|9mm|holsters?|ar-?15|glock|caliber|cbd|thc|vapes?|vaping|nicotine|cannabis|kratom)\y')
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
revoke all on function public.gift_guides(int) from public, anon, authenticated;
grant execute on function public.gift_guides(int) to service_role;
