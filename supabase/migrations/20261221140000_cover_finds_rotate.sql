-- Welcome-screen covers (Dec 21): every cover from a different category, and the set rotates.
-- * One find per category, so the screen reads broad: fragrance, watches, style, home, collectibles, cars,
--   accessories, sneakers (always last).
-- * Rotates every hour: each category draws from its 12 best recent finds, and the order changes too.
-- * Smaller categories (home, collectibles, cars, accessories) rarely have likes yet, so a strong match score
--   counts there too.
-- * Left out: underwear and swimwear, and titles that are only a model code.
-- Also: more gun parts were still filed under furniture (charging handles, bolt catches, stocks from armories);
-- the shared banned-goods check now catches them for the covers and the website feeds.

create or replace function public.is_banned_goods(t text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select lower(coalesce(t, '')) ~ '\y(guns?|firearms?|rifles?|pistols?|handguns?|shotguns?|suppressors?|silencers?|ammo|ammunition|9mm|5\.56|holsters?|ar-?15|ar-?10|glock|caliber|cbd|thc|vapes?|vaping|nicotine|cannabis|kratom|weapons?|weaponlights?|picatinny|m-?lok|handguards?|magpul|surefire|daniel defense|aimpoint|eotech|holosun|primary arms|tactical|knives|knife|pocketknifes?|pocketknives|switchblades?|geissele|b5 systems|forward controls|bolt catch|charging handles?|ejection port|buffer tubes?|muzzle (brakes?|devices?)|flash hiders?|(upper|lower) receivers?|triggers? groups?|armory|armoury)\y'
      or lower(coalesce(t, '')) ~ '(primaryarms|palmettostatearmory|armory\.|brownells|opticsplanet|gunbroker)'
$$;

create or replace function public.cover_finds(p_n int default 8)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  with seed as (select to_char(now(), 'YYYYMMDDHH24') as s),
  recent as (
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
       and l.title ~ '[A-Za-z]{3,}.*\s.*[A-Za-z]{3,}'
       and l.title !~* '(\y(kids?|toddler|infant|baby|youth|gs|ps|td|grade school)\y|phero)'
       and l.title !~* '\y(bras?|bralettes?|underwear|lingerie|thongs?|briefs|boxers|panties|bikinis?|swimsuits?|bodysuits?|shapewear)\y'
       and not public.is_adult(l.title || ' ' || coalesce(l.brand, ''))
       and not public.is_adult_host(l.url)
       and not public.is_banned_goods(l.title || ' ' || coalesce(l.brand, '') || ' ' || coalesce(l.about, '') || ' ' || l.url)
     group by l.id
  ),
  good as (
    select * from items
     where saves >= 1 or users >= 2
        or (category in ('furniture', 'collectibles', 'accessories', 'cars') and best >= 65)
  ),
  pool as (
    select g.*, row_number() over (partition by category order by saves desc, users desc, best desc nulls last) as q from good g
  ),
  one_each as (
    select distinct on (p.category) p.* from pool p, seed
     where p.q <= 12 order by p.category, md5(p.id::text || seed.s)
  ),
  one_brand as (
    select distinct on (bk) o.* from one_each o, seed order by bk, md5(o.category || seed.s)
  ),
  picked as (
    select o.*, md5(o.category || seed.s) as k from one_brand o, seed
     order by (o.category = 'sneakers'), md5(o.category || seed.s)
     limit greatest(1, least(coalesce(p_n, 8), 12))
  )
  select jsonb_build_object('generated_at', now(), 'finds', coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'title', title, 'brand', brand, 'category', category, 'store', store,
                                        'image', image_url, 'note', left(about, 160))
                     order by (category = 'sneakers'), k)
      from picked), '[]'::jsonb))
$$;
revoke all on function public.cover_finds(int) from public, anon, authenticated;
grant execute on function public.cover_finds(int) to service_role;
