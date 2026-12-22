-- Overseas stores (Dec 22): keep them, but price them right and say where they ship from.
-- * Kith UK and Kith EU were recorded as pricing in dollars: a store's currency was read from cart.js, which answers
--   in the visitor's currency, while products.json lists the store's own (pounds, euros). A £53 item showed as $53.
--   Stores now read meta.json (the store's own currency); every Shopify store's currency is re-read.
-- * Listings from overseas sites found by search (sinn.de, ebay.de, .com.au, .jp) had local prices shown as dollars.
--   A listing with no currency of its own now takes its store's, or its web address's (.de, .co.uk, uk., eu. ...),
--   and is converted to dollars at the day's rate; with no rate, the price is hidden ("See store") rather than wrong.
-- * Every overseas listing says so on the card: "Kith (ships from UK)". The find page already notes import fees.

-- The currency a web address suggests, or null for US / unknown.
create or replace function public.currency_of_site(u text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case
    when h ~ '(\.co\.uk|\.uk)$' or h ~ '^uk\.' then 'GBP'
    when h ~ '\.(de|fr|it|es|nl|be|at|ie|fi|pt|gr|lu)$' or h ~ '^(eu|de|fr|it|es|nl)\.' then 'EUR'
    when h ~ '\.au$' or h ~ '^au\.' then 'AUD'
    when h ~ '\.jp$' or h ~ '^jp\.' then 'JPY'
    when h ~ '\.ca$' or h ~ '^ca\.' then 'CAD'
    when h ~ '\.se$' then 'SEK'
    when h ~ '\.ch$' then 'CHF'
    when h ~ '\.dk$' then 'DKK'
    when h ~ '\.no$' then 'NOK'
    when h ~ '\.nz$' then 'NZD'
    when h ~ '\.kr$' then 'KRW'
    else null end
  from (select coalesce(public.host_of(u), '') as h) x
$$;

-- Where a currency's items ship from, for the card.
create or replace function public.region_of_currency(c text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case c when 'GBP' then 'UK' when 'EUR' then 'Europe' when 'AUD' then 'Australia' when 'JPY' then 'Japan'
    when 'CAD' then 'Canada' when 'SEK' then 'Sweden' when 'CHF' then 'Switzerland' when 'DKK' then 'Denmark'
    when 'NOK' then 'Norway' when 'NZD' then 'New Zealand' when 'KRW' then 'Korea' when 'ZAR' then 'South Africa'
    else 'outside the US' end
$$;

create or replace function public.listing_intl() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare
  cur text;
  rate numeric;
  region text;
begin
  if new.url is null then return new; end if;
  cur := nullif(new.orig_currency, 'USD');
  if cur is null and new.orig_currency is null then
    -- No currency of its own: the store's, if known; otherwise its web address's.
    select s.currency into cur from public.stores s where s.domain = public.host_of(new.url) and s.currency is not null limit 1;
    if cur is null then cur := public.currency_of_site(new.url); end if;
    cur := nullif(cur, 'USD');
    if cur is not null and new.price is not null and new.price > 0
       and (tg_op = 'INSERT' or new.price is distinct from old.price) then
      select usd into rate from public.fx_rates where currency = cur;
      new.orig_price := new.price;
      new.orig_currency := cur;
      new.price := case when rate is null then null else round(new.price * rate, 2) end;
    elsif cur is not null and new.price is null then
      new.orig_currency := cur;
    end if;
  end if;
  if cur is not null then
    new.tags := array(select distinct unnest(coalesce(new.tags, '{}'::text[]) || array['intl']));
    region := public.region_of_currency(cur);
    if coalesce(new.source, '') !~* ('\y(' || region || '|ships from)\y') then
      new.source := btrim(coalesce(nullif(new.source, ''), public.host_of(new.url))) || ' (ships from ' || region || ')';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.listing_intl() from public, anon, authenticated;

drop trigger if exists listings_intl on public.listings;
create trigger listings_intl before insert or update of price, url, source, orig_currency on public.listings
  for each row execute function public.listing_intl();

-- Stores whose currency was read wrongly: fix the two known, and re-read every Shopify store's on its next visit.
update public.stores set currency = 'GBP' where domain = 'uk.kith.com';
update public.stores set currency = 'EUR' where domain = 'eu.kith.com';
update public.stores set currency = null where shopify and currency = 'USD' and public.currency_of_site('https://' || domain) is not null
  and domain not in ('eu.aimeleondore.com');

-- Existing listings: local prices stored as dollars (Kith UK/EU catalogs, overseas sites found by search).
update public.listings l
   set orig_price = l.price, orig_currency = c.cur,
       price = (select round(l.price * r.usd, 2) from public.fx_rates r where r.currency = c.cur)
  from (select x.id,
               coalesce((select s.currency from public.stores s where s.domain = public.host_of(x.url) and s.currency is not null limit 1),
                        public.currency_of_site(x.url)) as cur
          from public.listings x where x.orig_currency is null and x.price is not null) c
 where l.id = c.id and c.cur is not null and c.cur <> 'USD';
-- Label every overseas listing (fires the trigger's labelling through source).
update public.listings set source = source where orig_currency is not null and orig_currency <> 'USD';
