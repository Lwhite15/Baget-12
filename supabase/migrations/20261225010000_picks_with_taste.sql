-- Picks and reasons that read like a person with taste (Larry, Dec 24 2026).
-- 1. Exact products someone says they already love are clues, not finds.
alter table public.agents add column if not exists loves text[] not null default '{}';

-- 2. Sold-out finds drop below everything else and come back to their real score when restocked.
alter table public.finds add column if not exists base_score int;

-- A reason built from a template instead of written by the scout.
create or replace function public.template_reason(w text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(w, '') = '' or w ~ '^(Matches your keywords|Shares your|From .* you like$|Made with .* you follow$|You''ve gone for|Like your taste photos|Fits your mission|Broad mission|In stock in your size|Heads up: you passed|A bit over your|Both scouts found)'
$$;

-- The first plain sentence or two about a product, short enough for a card. Sentences about the listing itself are skipped.
create or replace function public.about_reason(p text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare s text; o text := '';
begin
  -- Some descriptions have a stray space inside decimals ("5. 9 ounces").
  foreach s in array regexp_split_to_array(regexp_replace(coalesce(p, ''), '(\d)\. (\d)', '\1.\2', 'g'), '(?<=[.!?])\s+(?=[A-Z])') loop
    s := btrim(s);
    continue when s = '' or s ~* '\m(listing|listed|lists|per the store|retailer|the store|seller|presale)\M';
    exit when (o = '' and length(s) > 200) or (o <> '' and length(o) + length(s) + 1 > 150);
    o := btrim(o || ' ' || s);
  end loop;
  return nullif(o, '');
end $$;

-- New finds: scout-written picks rank first (a taste scout's template finds stop at 59), sold-out ones go last, and a
-- template find opens with what the product is. English only: descriptions are written in English.
create or replace function public.finds_taste() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare l record; foc text; lang text; r text;
begin
  select sold_out, drop_at, about into l from public.listings where id = new.listing_id;
  select a.focus, coalesce(p.settings ->> 'lang', 'en') into foc, lang
    from public.agents a join public.profiles p on p.id = a.user_id where a.id = new.agent_id;
  if public.template_reason(new.why[1]) then
    if coalesce(foc, 'interest') <> 'specific' then new.score := least(new.score, 59); end if;
    r := public.about_reason(l.about);
    if r is not null and lang like 'en%' then new.why := array[r] || coalesce(new.why, '{}'); end if;
  end if;
  if l.sold_out and (l.drop_at is null or l.drop_at < now()) then
    new.base_score := new.score;
    new.score := least(new.score, 30);
  end if;
  return new;
end $$;
drop trigger if exists finds_taste on public.finds;
create trigger finds_taste before insert on public.finds for each row execute function public.finds_taste();

-- A listing sells out, restocks or gets its description later: its open finds follow.
create or replace function public.listing_taste() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r text;
begin
  if new.sold_out is distinct from old.sold_out then
    if new.sold_out and (new.drop_at is null or new.drop_at < now()) then
      update public.finds set base_score = coalesce(base_score, score), score = least(score, 30)
       where listing_id = new.id and status = 'open';
    elsif not new.sold_out then
      update public.finds set score = base_score, base_score = null
       where listing_id = new.id and base_score is not null;
    end if;
  end if;
  if new.about is distinct from old.about then
    r := public.about_reason(new.about);
    if r is not null then
      update public.finds f set why = array[r] || f.why
        from public.profiles p
       where p.id = f.user_id and coalesce(p.settings ->> 'lang', 'en') like 'en%'
         and f.listing_id = new.id and f.status = 'open' and public.template_reason(f.why[1]);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists listing_taste on public.listings;
create trigger listing_taste after update of sold_out, about on public.listings for each row
  when (new.sold_out is distinct from old.sold_out or new.about is distinct from old.about)
  execute function public.listing_taste();

revoke all on function public.finds_taste(), public.listing_taste() from public, anon, authenticated;

-- Finds already waiting: same rules.
update public.finds f set score = least(f.score, 59) from public.agents a
 where a.id = f.agent_id and f.status = 'open' and a.focus is distinct from 'specific'
   and f.score > 59 and public.template_reason(f.why[1]);
update public.finds f set why = array[public.about_reason(l.about)] || f.why
  from public.listings l, public.profiles p
 where l.id = f.listing_id and p.id = f.user_id and f.status = 'open' and coalesce(p.settings ->> 'lang', 'en') like 'en%'
   and public.template_reason(f.why[1]) and public.about_reason(l.about) is not null;
update public.finds f set base_score = f.score, score = least(f.score, 30)
  from public.listings l where l.id = f.listing_id and f.status = 'open' and f.base_score is null
   and l.sold_out and (l.drop_at is null or l.drop_at < now());
-- Decants from sample shops, for scouts that didn't ask for samples.
update public.finds f set score = least(f.score, 30)
  from public.listings l, public.agents a
 where l.id = f.listing_id and a.id = f.agent_id and f.status = 'open' and l.category = 'fragrance'
   and (l.source || ' ' || array_to_string(l.traits, ' ')) ~* 'decant'
   and (coalesce(a.mission_custom, '') || ' ' || array_to_string(a.keywords || a.traits, ' ')) !~* '(sample|decant|travel|mini)';
