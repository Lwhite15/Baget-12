-- Store tags and store ids were saved as if they were taste and brands:
-- * Shopify-style tags ("filter-gender_men", "dev-season-aw26", "brand_nike jordan") sat in 4,500 listings' details
--   and, through likes, in scouts' taste. They showed up in reasons ("Shares your brand_new balance details").
-- * One store sends numeric ids as the brand ("2718", "2127"), shown on product photos.
-- Every listing and scout write now keeps only real style words, and a brand of 4+ digits (or "0") is dropped.
-- The ones already saved are cleaned below; numeric brands get the real one back from the title when it starts with
-- a brand Baget knows.
create or replace function public.real_trait(t text) returns boolean
language sql immutable parallel safe as $$
  select length(btrim(t)) between 2 and 30 and btrim(t) !~ '[_:=|]' and btrim(t) !~ '^[0-9]+$'
     and btrim(t) !~* '^(dev|filter|seg|alttext|attribute|category|department|color|colour|brand|collection|drop|tag|type|size|gender|style|sku|season|swatch|[a-z])-'
$$;

create or replace function public.clean_traits(x text[]) returns text[]
language sql immutable parallel safe as $$
  select coalesce(array_agg(t order by o), '{}') from (
    select distinct on (lower(btrim(t))) btrim(t) as t, o from unnest(x) with ordinality u(t, o)
     where public.real_trait(t) order by lower(btrim(t)), o) z
$$;

create or replace function public.clean_listing_details() returns trigger
language plpgsql as $$
begin
  if new.traits is not null then new.traits := public.clean_traits(new.traits); end if;
  if btrim(coalesce(new.brand, '')) ~ '^([0-9]{4,}|0+)$' then new.brand := ''; end if;
  return new;
end $$;
drop trigger if exists listings_clean_details on public.listings;
create trigger listings_clean_details before insert or update of traits, brand on public.listings
  for each row execute function public.clean_listing_details();

create or replace function public.clean_agent_traits() returns trigger
language plpgsql as $$
begin
  if new.traits is not null then new.traits := public.clean_traits(new.traits); end if;
  return new;
end $$;
drop trigger if exists agents_clean_traits on public.agents;
create trigger agents_clean_traits before insert or update of traits on public.agents
  for each row execute function public.clean_agent_traits();

-- Already saved: numeric brands first (the real brand from the title when it starts with a known one), then traits.
with known as (
  select brand, lower(brand) as lb from public.listings
   where brand ~ '[A-Za-z]' and length(brand) between 2 and 40
   group by brand having count(*) >= 3
),
fix as (
  select l.id, (select k.brand from known k where lower(l.title) like k.lb || ' %' order by length(k.lb) desc limit 1) as b
    from public.listings l where btrim(coalesce(l.brand, '')) ~ '^([0-9]{4,}|0+)$'
)
update public.listings l set brand = coalesce(f.b, '') from fix f where f.id = l.id;

update public.listings set traits = traits
 where exists (select 1 from unnest(traits) t where not public.real_trait(t));
update public.agents set traits = traits
 where exists (select 1 from unnest(traits) t where not public.real_trait(t));
