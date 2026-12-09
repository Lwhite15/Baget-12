-- Holiday gift guides for the website: picks from what Baget's scouts found in the last 30 days, grouped into guides
-- people search for. Same exclusions as the weekly list (adult, weapons, vaping, cannabis, sold out), one listing per
-- product, at most 2 per brand per guide, and a guide only appears when 3+ different people's scouts fed it.
-- The website drops near-duplicate products (the same model from two stores) before showing 12.
-- Prices pick the guide ("under $50") but aren't shown, since stored prices are sometimes out of date.
create or replace function public.gift_guides(p_per int default 12)
returns jsonb language sql stable security definer set search_path = public as $$
  with recent as (
    select f.listing_id, f.user_id, f.status, f.score from public.finds f
     where f.created_at > now() - interval '30 days' and f.agent_id is not null
  ),
  items as (
    select l.id, l.title, l.brand, l.category, l.price, public.host_of(l.url) as store, l.brand_k,
           l.brand_k || '|' || array_to_string(array(select distinct w from unnest(l.title_w) w order by w), ' ') as pk,
           array_agg(distinct r.user_id) as users,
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
  )
  select jsonb_build_object(
    'generated_at', now(),
    'guides', coalesce((
      select jsonb_agg(jsonb_build_object('key', g.key, 'items', g.items) order by g.ord)
        from (select key, min(ord) as ord,
                     jsonb_agg(jsonb_build_object('id', id, 'title', title, 'brand', brand, 'store', store) order by r) as items
                from kept where key in (select key from open_guides) group by key) g), '[]'::jsonb))
$$;
revoke all on function public.gift_guides(int) from public, anon, authenticated;
grant execute on function public.gift_guides(int) to service_role;
