-- Apple (1.1.3) and Google Play (Dangerous Products) don't allow apps that help sell guns or ammunition. The server skips
-- them (_shared/weapons.ts); this is the database's backstop with the same lists. Sights, slings, lights, holsters, clothing
-- and toys are fine.
create or replace function public.is_weapon(p_title text, p_brand text, p_category text, p_url text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select case
    when coalesce(p_category, '') in ('sneakers', 'fragrance', 'watches', 'cars', 'homes', 'apparel') then false
    when coalesce(p_title, '') ~* '\y(?:suppressors?|silencers?|fmj|(?:full|total) metal jacket|jacketed hollow ?point|ammunition|pmags?|bump ?stocks?|auto ?sears?|forced reset triggers?|bolt carriers?|flash hiders?|muzzle (?:brakes?|devices?)|hand ?guards?|(?:upper|lower) receivers?|complete (?:uppers?|lowers?)|(?:pistol|rifle|shotgun|carbine|ar-?15) (?:stocks?|barrels?|braces?|magazines?|mags?|triggers?|slides?|kits?|builds?|uppers?|lowers?)|(?:semi-?auto(?:matic)?|bolt[- ]action|lever[- ]action|braced|braceless|ar|ar-?15) (?:pistols?|rifles?|carbines?|shotguns?)|magazine extensions?|(?:grain|gr\.?|centerfire|rimfire|handgun|pistol|rifle|shotgun|9 ?mm|luger|bulk) ammo|\d+-?(?:rounds?|rds?) (?:mags?|magazines?)|9 ?mm luger|300 ?(?:blk|blackout|aac blackout)|338 arc|5\.56(?:x45)?(?:mm)? nato|223 (?:rem|remington|wylde))\y'
      then coalesce(p_title, '') !~* '\y(?:t-?shirts?|tees?|hood(?:ie|y|ies)s?|posters?|vinyl|lp|blu-?ray|dvd|4k|exhausts?|mufflers?|motorcycles?|pedals?|noise|surge|airsoft|nerf|lego|toys?|appetite)\y'
    when coalesce(p_title, '') ~* '\y(?:holsters?|slings?|optics?|red dots?|reflex|sights?|(?:rifle)?scopes?|magnifiers?|risers?|lights?|weapon ?lights?|flashlights?|lasers?|remote switch|bipods?|rail sections?|cleaning|gun safes?|safes?|cases?|bags?|backpacks?|pouch(?:es)?|crates?|cans? (?:cooler|holder)|targets?|ear ?(?:muffs?|plugs?|pro)|toys?|nerf|lego|airsoft|bb|cap guns?|water (?:guns?|pistols?)|squirt|gundam|gunpla|funko|figures?|figurines?|statues?|replicas?|props?|model kits?|star wars|blasters?|sex pistols|paddles?|posters?|prints?|patch(?:es)?|stickers?|pins?|keychains?|ornaments?|books?|cards?|decks?|games?|vinyl|lp|cds?|records?|mugs?|glass(?:es)?|knives|knife|watch(?:es)?|lighters?|cufflinks?|necklaces?|bracelets?|rings?|earrings?|pendants?|shirts?|t-?shirts?|tees?|hood(?:ie|y|ies)s?|sweat(?:shirts?|pants?)|jackets?|vests?|pants?|jeans?|shorts?|belts?|socks?|hats?|caps?|beanies?|gloves?|boots?|shoes?|sneakers?)\y'
      or btrim(coalesce(p_brand, '')) ~* '^(?:trijicon|vortex(?: optics)?|aimpoint|holosun|streamlight|leupold|eotech)$' then false
    when coalesce(p_title, '') ~* '\y(?:firearms?|handguns?|pistols?|rifles?|shotguns?|revolvers?|carbines?|ar-?1[05]s?|ak-?47s?|ammo|glock \d+|precision stock)\y' then true
    when btrim(coalesce(p_brand, '')) ~* '^(?:silencerco|dead air(?: silencers| armament)?|gemtech|rugged suppressors|thunder beast(?: arms)?|griffin armament|otter creek labs|huxwrx|yhm|yankee hill(?: machine)?|dpms(?: panther arms)?|panther arms|noveske|cmmg|radical firearms|diamondback firearms|radian weapons|triarc systems|primary weapons systems|sons of liberty gun works|black rain ordnance|andro corp industries|lmt defense|bcm|bravo company|geissele(?: automatics)?|palmetto state armory|banish|silencer central|jk armament|precision armament|diligent defense|radical defense|exigent defense|silent steel(?: usa)?|tuna cans|advanced armament(?: company)?|aac|.*suppress.*|.*silencer.*|energetic armament|aero precision|daniel defense|maxim defense|lwrc|fiocchi|maxxtech|magtech|sellier & bellot|prvi partizan|zsr|igman|cci(?: ammo)?)$' then true
    else coalesce(substring(p_url from '^https?://([^/?#]+)'), '') ~* 'silencer|suppressor|firearm|gunbroker|grabagun|budsgun|gunprime|gunmag|guns\.com|gunsamerica|gun\.deals|impactguns|classicfirearms|palmettostatearmory|capitolarmory|ammo(?:man|depot|togo|forsale)|bulkammo|sgammo|luckygunner|ammunition|gemtech\.com|thunderbeastarms|huxwrx|ottercreeklabs|hansohnbrothers'
  end
$$;
revoke all on function public.is_weapon(text, text, text, text) from public, anon, authenticated;

-- A weapon listing is kept only as background ("intel"), which For You, trending, gift guides, the daily drop, setup and
-- the website all leave out.
create or replace function public.listing_weapon() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not ('intel' = any(coalesce(new.tags, '{}'))) and public.is_weapon(new.title, new.brand, new.category, new.url) then
    new.tags := coalesce(new.tags, '{}') || array['intel', 'weapon'];
  end if;
  return new;
end $$;
drop trigger if exists listings_zz_weapon on public.listings;
create trigger listings_zz_weapon before insert or update of title, brand, category, url, tags on public.listings
  for each row execute function public.listing_weapon();

-- And it never becomes a find.
create or replace function public.finds_no_weapon() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if exists (select 1 from public.listings l where l.id = new.listing_id and public.is_weapon(l.title, l.brand, l.category, l.url)) then
    return null;
  end if;
  return new;
end $$;
drop trigger if exists finds_no_weapon on public.finds;
create trigger finds_no_weapon before insert on public.finds for each row execute function public.finds_no_weapon();
revoke all on function public.listing_weapon(), public.finds_no_weapon() from public, anon, authenticated;

-- What's already there. Each find's old status is kept so this can be undone.
create table if not exists public.weapon_finds_hidden (
  find_id uuid primary key references public.finds(id) on delete cascade,
  status text not null, watching boolean, hidden_at timestamptz not null default now());
alter table public.weapon_finds_hidden enable row level security;
revoke all on public.weapon_finds_hidden from public, anon, authenticated;

update public.listings set tags = coalesce(tags, '{}') || case when 'intel' = any(coalesce(tags, '{}')) then array['weapon'] else array['intel', 'weapon'] end
 where not ('weapon' = any(coalesce(tags, '{}'))) and public.is_weapon(title, brand, category, url);
insert into public.weapon_finds_hidden (find_id, status, watching)
  select f.id, f.status, f.watching from public.finds f join public.listings l on l.id = f.listing_id
   where f.status in ('open', 'liked') and 'weapon' = any(l.tags)
  on conflict do nothing;
update public.finds f set status = 'removed', watching = false from public.weapon_finds_hidden h where h.find_id = f.id and f.status in ('open', 'liked');
update public.notes n set read = true from public.weapon_finds_hidden h where h.find_id = n.find_id and not n.read;
