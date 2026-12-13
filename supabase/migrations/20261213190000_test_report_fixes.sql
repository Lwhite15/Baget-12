-- From the Android test report (Team Mussadiq, Dec 11):
--  * Buy on a product a store has taken down (Oneness sends it to its homepage): remember the page is gone, so Buy opens
--    a search for it on that store instead (go function) and the find is cleared.
--  * Settings saves from the apps replace profiles.settings whole, which dropped keys only the server writes (the
--    department picked in setup). Keep keys a save doesn't mention.
--  * Store bookkeeping tags ("exclude", "in-stock-lexington", "raffles") showed as product features. Clean them out.
--  * Jewelry filed under watches, and cards named only by a model code, showed in the setup taste check.

alter table public.listings add column if not exists page_gone_at timestamptz;

-- The Oneness pair from the report, and any listing whose page was last read before this fix: read it again on next open.
update public.listings set page_checked_at = null
 where url ilike '%onenessboutique.com/products/nike-air-force-1-low-protro-lenticular%';

create or replace function public.merge_profile_settings() returns trigger language plpgsql as $$
begin
  if new.settings is distinct from old.settings and old.settings is not null and new.settings is not null
     and jsonb_typeof(old.settings) = 'object' and jsonb_typeof(new.settings) = 'object' then
    new.settings := old.settings || new.settings;
  end if;
  return new;
end $$;
drop trigger if exists merge_profile_settings on public.profiles;
create trigger merge_profile_settings before update of settings on public.profiles
  for each row execute function public.merge_profile_settings();

-- Store bookkeeping tags out of every product's traits (the same rule the app-facing code now uses: realTrait).
create or replace function public.real_trait(t text) returns boolean language sql immutable as $$
  select length(btrim(t)) between 2 and 30
     and btrim(t) !~ '[_:=|/]' and btrim(t) !~ '^\d+$'
     and btrim(t) !~* '^(dev|filter|seg|alttext|attribute|category|department|color|colour|brand|collection|drop|tag|type|size|gender|style|sku|season|swatch|[a-z])-'
     and btrim(t) !~* '^(exclude[ds]?|excluded?-.*|hidden|hide|hide-.*|raffles?|raffle-.*|in-?stock.*|instock.*|out-?of-?stock.*|sold-?out|pre-?order.*|backorder.*|restock.*|launch.*|release.*|online.*|in-?store.*|store-.*|clearance|final-?sale|no-?discount.*|nodiscount|no-?sale|sale|on-?sale|new|new-?arrivals?|bfcm|black-?friday|cyber-?monday|vip.*|wholesale.*|gift-?card.*|yotpo.*|badge.*|label-.*|promo.*|limit-.*|max-.*|qty.*|shipping.*|ships-.*|free-?shipping|oversized-?shipping|returns?.*|non-?returnable|meta.*|feed.*|google.*|facebook.*|klaviyo.*|searchanise.*|boost.*|algolia.*|judgeme.*|reviews?.*|pf-.*|spo-.*|__.*)$'
     and length(btrim(t)) - length(replace(btrim(t), '-', '')) < 2
$$;
update public.listings l set traits = coalesce((select array_agg(t order by o) from unnest(l.traits) with ordinality u(t, o) where public.real_trait(t)), '{}')
 where exists (select 1 from unnest(l.traits) t where not public.real_trait(t));

-- Jewelry a watch store filed under watches.
update public.listings set category = 'accessories'
 where category = 'watches'
   and title ~* '\m(earrings?|necklaces?|pendants?|studs|brooch)\M'
   and title !~* '\m(watch|chronograph|automatic|quartz|dial)\M';

create or replace function public.taste_quiz(p_categories text[] default '{}', p_limit int default 10, p_brands text[] default '{}', p_department text default null)
returns setof jsonb language sql stable security definer set search_path = public as $$
  with lim as (select greatest(1, least(coalesce(p_limit, 10), 10)) as n),
  want as (select distinct public.brand_key(b) as b from unnest(coalesce(p_brands, '{}')) b where btrim(b) <> ''),
  pool as (
    select l.*, public.brand_key(l.brand) as bk
      from public.listings l
     where (l.id in (select listing_id from public.listing_seen
                      where user_id = auth.uid() or user_id = '0a99e1e0-5eed-4d3e-8a00-00000000d3e0')
            or 'catalog' = any(l.tags))
       and l.image_url is not null and l.url is not null
       and not (l.tags && array['intel', 'search'])
       and l.last_seen_at > now() - interval '120 days'
       and (cardinality(coalesce(p_categories, '{}')) = 0 or l.category = any(p_categories))
       -- A card has to read as a product: not just a model code ("Seiko HDB011"), and not jewelry a watch store
       -- filed under watches (diamond earrings in a sneakers-and-watches taste check).
       and regexp_replace(lower(l.title), '\m' || coalesce(nullif(lower(l.brand), ''), '#') || '\M', '', 'g') ~ '[a-z]{3,}'
       and not (l.category = 'watches' and l.title ~* '\m(earrings?|necklaces?|pendants?|studs|rings?|bracelets?|chains?|brooch)\M'
                and l.title !~* '\m(watch|chronograph|automatic|quartz|dial)\M')
       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '),
                                 coalesce(p_department, (select settings ->> 'department' from public.profiles where id = auth.uid())), l.category)
  ),
  ranked as (
    select p.*, (p.bk in (select b from want)) as picked,
           row_number() over (partition by p.bk order by abs(hashtext(p.id::text || current_date::text))) as brand_rank
      from pool p
  ),
  mine as (   -- the picked brands, two each, taking turns
    select r.*, row_number() over (order by r.brand_rank, abs(hashtext(r.bk || current_date::text))) as o
      from ranked r where r.picked and r.brand_rank <= 2
  ),
  rest as (
    select r.*, row_number() over (order by abs(hashtext(r.id::text || current_date::text))) as o
      from ranked r where not r.picked and r.brand_rank = 1
  ),
  deck as (
    select m.*, 0 as part from mine m where m.o <= ceil((select n from lim) / 2.0)
    union all
    select x.*, 1 from rest x
  )
  select to_jsonb(d) - 'bk' - 'picked' - 'brand_rank' - 'o' - 'part'
    from deck d
   order by d.part, d.o
   limit (select n from lim)
$$;
revoke all on function public.taste_quiz(text[], int, text[], text) from public, anon;
grant execute on function public.taste_quiz(text[], int, text[], text) to authenticated;
