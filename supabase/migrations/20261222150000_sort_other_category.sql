-- Server fixes from the Dec 22 audit, part 2: one find in five landed in "other" (scouts described in people's own
-- words). Where a find clearly belongs to a category the apps know, it goes there; the rest stays "other" until the
-- apps learn outdoor, tech and beauty. Weapons and their parts stay "other" and off public screens.

create or replace function public.guess_category(t text, b text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case
    when public.is_banned_goods(concat_ws(' ', t, b)) then null
    when concat_ws(' ', t, b) ~* '\m(lego|pok[eé]mon|tcg|trading cards?|booster (box|bundle|display|pack)s?|elite trainer|psa \d|bgs \d|cgc \d|graded|funko|vinyl records?|\d+\s?rpm|first press(ing)?|lp\M|comic|figurine|action figure|hot wheels|bearbrick|be@rbrick|kaws)' then 'collectibles'
    when concat_ws(' ', t, b) ~* '\m(eau de (parfum|toilette)|extrait|parfum|cologne|perfume)\M' then 'fragrance'
    when t ~* '\m(jacket|hoodie|sweatshirt|sweater|cardigan|fleece|coat|parka|vest|gilet|shirt|tee|t-shirt|polo|pants|trousers|jeans|chinos|shorts|denim|overshirt|crewneck|knit)s?\M' then 'apparel'
    when t ~* '\m(bag|backpack|tote|duffel|wallet|card holder|sunglasses|belt|cap|hat|beanie|scarf|gloves|necklace|bracelet|ring|earrings|keychain|key ring)s?\M' then 'accessories'
    else null end
$$;

create or replace function public.listing_sort_other() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare g text;
begin
  if new.category = 'other' then
    g := public.guess_category(new.title, new.brand);
    if g is not null then new.category := g; end if;
  end if;
  return new;
end $$;
revoke all on function public.listing_sort_other() from public, anon, authenticated;
drop trigger if exists listings_sort_other on public.listings;
create trigger listings_sort_other before insert or update of category, title on public.listings
  for each row execute function public.listing_sort_other();

update public.listings set category = public.guess_category(title, brand)
 where category = 'other' and public.guess_category(title, brand) is not null;
