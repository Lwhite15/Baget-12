-- Server fixes from the Dec 22 audit, part 1.
-- * Kids' items in For You: store catalogs feed For You without the kids check scouts get (a Grade School Air Jordan 4
--   showed to an adult). Now the same check, unless one of the person's scouts hunts for a child.
-- * ALL-CAPS titles ("AIR FOAMPOSITE PRO") read as shouting on every card: shown in title case now, keeping model
--   codes (990V4, MM6), short codes (OG, SP, GS) and known initials (GTX, NRG, ACG, PSA).

create or replace function public.kids_item(t text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(t, '') ~* ('\m(youth|grade ?school|pre-?school|toddlers?|infants?|little kids?|big kids?|kids|children|boys|girls)\M'
                             || '|\m(kid|child|boy|girl)''s\M|\((gs|ps|td|bp)\)|\m(gs|ps|td)(\s|$)')
$$;

create or replace function public.wants_kids(p_user uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.agents a
     where a.user_id = p_user
       and (public.kids_item(concat_ws(' ', a.mission_custom, a.size, array_to_string(a.keywords, ' '), array_to_string(a.traits, ' ')))
            or coalesce(a.mission_custom, '') ~* '\m(son|daughter|nephew|niece|grandkids?|grandson|granddaughter|kid|kids|child|children)\M'))
$$;
revoke all on function public.wants_kids(uuid) from public, anon, authenticated;

create or replace function public.for_you(p_limit integer DEFAULT 24)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  lim int := greatest(1, least(coalesce(p_limit, 24), 200));
begin
  if uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if not exists (select 1 from public.agents a where a.user_id = uid) then return; end if;
  return query
  with
  taste as materialized (select f, sum(w) as w from public.taste_features(uid) group by f),
  kw as (select distinct lower(k) as k from public.agents a, unnest(a.keywords) k where a.user_id = uid and length(k) >= 3),
  cap as (select max(price_note) as p from public.agents where user_id = uid and price_note > 0),
  -- What they hunt: their scouts' categories, plus the categories a typed-in mission's finds actually landed in
  -- (a vinyl scout's records), never every category just because one scout has a custom mission.
  cats as (
    select distinct a.mission_category as c from public.agents a where a.user_id = uid and a.mission_category is not null
    union
    select distinct l.category from public.finds f join public.agents a on a.id = f.agent_id join public.listings l on l.id = f.listing_id
     where f.user_id = uid and a.mission_category is null and l.category is not null
  ),
  -- Neighbors a discovery can come from, only when it shares something they like. Never unrelated (no cars for a perfume person).
  near as (
    select distinct n.c from cats join (values
      ('sneakers', 'apparel'), ('sneakers', 'accessories'), ('apparel', 'sneakers'), ('apparel', 'accessories'),
      ('accessories', 'apparel'), ('accessories', 'watches'), ('watches', 'accessories'),
      ('furniture', 'collectibles'), ('collectibles', 'furniture'),
      ('fragrance', 'accessories'), ('fragrance', 'watches')) as n(f, c) on n.f = cats.c
     where n.c not in (select c from cats)
  ),
  -- Brands they already know: anything their scouts showed them or they reacted to.
  known as (
    select distinct l.brand_k as b from public.finds f join public.listings l on l.id = f.listing_id where f.user_id = uid and l.brand <> ''
    union select distinct l.brand_k from public.feed_reactions r join public.listings l on l.id = r.listing_id where r.user_id = uid and l.brand <> ''
  ),
  anycat as (select false as v),
  hidden as (
    select listing_id from public.finds where user_id = uid
    union select listing_id from public.feed_reactions where user_id = uid and action in ('dismiss', 'like')
  ),
  -- Only products your own scouts came across, plus Baget's house catalog (its own account, never a real person's).
  pool as (
    select listing_id from public.listing_seen where user_id = uid or user_id = '0a99e1e0-5eed-4d3e-8a00-00000000d3e0'
    -- Store catalogs Baget reads itself (public store listings, not anyone's scouts), in what they hunt or its neighbors.
    union
    select l.id from public.listings l
     where 'catalog' = any(l.tags) and l.last_seen_at > now() - interval '30 days'
       and (l.category in (select c from cats) or l.category in (select c from near) or (select v from anycat))
  ),
  -- What they've passed on or cleared, as brand + product words, worked out once.
  gone as materialized (
    select distinct pl.brand_k as b, pl.title_h as h, pl.title_dh as dh, cardinality(pl.title_h) as n
      from public.finds px join public.listings pl on pl.id = px.listing_id
     where px.user_id = uid and px.status in ('passed', 'removed')
  ),
  base0 as materialized (
    select l.id, l.brand, l.category, l.title, l.price, l.market, l.first_seen_at, l.traits,
           array['b:' || l.brand_k, 'c:' || l.category] || coalesce(array(select 't:' || lower(x) from unnest(l.traits) x), '{}') as feats,
           l.brand_k as bk, l.title_h as th, l.title_dh as tdh,
           array(select distinct lower(x) from unnest(l.traits) x) as ltr,
           l.title_wf as twf, l.title_wa as twa
      from public.listings l
     where l.id in (select listing_id from pool)
       and l.image_url is not null and l.url is not null
       and not (l.tags && array['intel', 'search'])
       and l.last_seen_at > now() - interval '21 days'   -- fresh: checked by a scout in the last three weeks
       and (l.category in (select c from cats) or l.category in (select c from near) or (select v from anycat))
       and not exists (select 1 from hidden h where h.listing_id = l.id)
       -- Kids' sizes only for someone hunting for a child (store catalogs skipped the check scouts already do).
       and (not public.kids_item(l.title || ' ' || coalesce(l.url, '')) or public.wants_kids(uid))
       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '),
                                 (select settings ->> 'department' from public.profiles where id = uid), l.category)
  ),
  -- Nor the same product from another store, once they've passed on it or cleared it. Only rows from a brand they
  -- passed on get their title words checked, so this stays quick for people with hundreds of passes.
  base1 as materialized (
    select b0.*, cardinality(b0.th) as tn, b0.bk in (select b from gone) as check_gone from base0 b0
  ),
  -- Matched by brand first (a hash join), so each candidate only meets the passed finds of its own brand.
  twins as (
    select distinct b1.id from base1 b1 join gone g on g.b = b1.bk
     where b1.check_gone
       and least(g.n, b1.tn) * 10 >= greatest(g.n, b1.tn) * 7
       and extensions.icount(extensions._int_inter(g.h, b1.th)) * 10 >= greatest(g.n, b1.tn) * 7
       and public.same_hashes(g.h, g.dh, b1.th, b1.tdh)
  ),
  base as (
    select b1.id, b1.brand, b1.bk, b1.category, b1.title, b1.price, b1.market, b1.first_seen_at, b1.traits, b1.ltr, b1.feats, b1.twf, b1.twa
      from base1 b1
     where b1.id not in (select id from twins)
  ),
  -- The finds that seed "comparable": liked ones first, then the newest.
  seeds as (
    select l.id, l.category, l.brand_k as b, l.traits, l.price,
           -- How the reason names it: a bare one-word title ("OG") gets its brand in front; if that's still too
           -- short to mean anything, the reason says "something you saved" instead.
           case when length(t.label) >= 8 then t.label end as title,
           array(select distinct lower(x) from unnest(l.traits) x) as ltr,
           l.title_wf as twf, l.title_wa as twa
      from public.finds f join public.listings l on l.id = f.listing_id
     cross join lateral (select case
         when position(' ' in btrim(l.title)) = 0 or length(btrim(l.title)) < 12
           then case when coalesce(btrim(l.brand), '') <> '' and lower(btrim(l.title)) not like lower(btrim(l.brand)) || '%'
                     then btrim(l.brand) || ' ' || btrim(l.title) else btrim(l.title) end
         else btrim(l.title) end as label) t
     where f.user_id = uid and f.status in ('open', 'liked', 'acquired') and not (l.tags && array['intel', 'search'])
     order by (f.status <> 'open') desc, f.created_at desc
     limit 25
  ),
  -- Scored first (brand, shared details, price), then only promising pairs get their titles compared.
  sim_pre as materialized (
    select b.id, s.title as seed, b.twf, b.twa, s.twf as stwf, s.twa as stwa,
           bp.p + tc.c + (case when s.price > 0 and b.price between s.price * 0.6 and s.price * 1.6 then 1 else 0 end) as pts,
           bp.p + tc.c as pts_core
      from base b join seeds s on s.category = b.category
      cross join lateral (select case when s.b <> '' and b.bk = s.b then 2 else 0 end as p) bp
      cross join lateral (select count(*) as c from unnest(b.ltr) x where x = any(s.ltr)) tc
     where (b.category in (select c from cats) or (select v from anycat))
  ),
  sim_all as (
    select id, seed, pts, pts_core from sim_pre
     where pts >= 2 and pts_core >= 1
       and public.words_overlap(stwf, twa) < 0.6 and public.words_overlap(twf, stwa) < 0.6
  ),
  sim as (
    -- Comparable means the same brand or a shared detail, not just the category and a similar price.
    select distinct on (id) id, seed, pts from sim_all where pts >= 2 and pts_core >= 1 order by id, pts desc
  ),
  sim_titled as (select s.*, l.title, l.brand_k as brand,
                        l.title_wf as twf, l.title_wa as twa,
                        row_number() over (partition by l.brand_k order by s.pts desc, s.id) as rb
                   from sim s join public.listings l on l.id = s.id),
  -- One of each product: the same item from two stores shows once.
  -- At most 2 from any one brand, spread out: brand's best first, then the next brand's best. Walked in that order
  -- and stopped once the row is full, so only the first few candidates get compared with the rest (a heavy account
  -- has ~2,000 candidates; checking every one against every other took most of For You's time).
  sim_order as materialized (
    select s.id, s.seed, s.pts, s.rb, s.twf from sim_titled s where s.rb <= 2 order by s.rb, s.pts desc, s.id
  ),
  sim_first as (
    select s.* from sim_order s
     where not exists (select 1 from sim_titled o where (o.pts > s.pts or (o.pts = s.pts and o.id < s.id))
                         and s.twf && o.twa and public.words_overlap(s.twf, o.twa) >= 0.6)
     limit (ceil(lim / 4.0) + 2)::int
  ),
  sim_kept as (select s.id, s.seed, s.pts, row_number() over (order by s.rb, s.pts desc, s.id) as r from sim_first s),
  tf as (
    select b.id, sum(t.w) as fs, (array_agg(t.f order by t.w desc) filter (where t.w > 0.75))[1] as top_f
      from base b cross join lateral (select distinct x from unnest(b.feats) x) as bf(f) join taste t on t.f = bf.f
     group by b.id
  ),
  kh as (
    select b.id, count(*) as kh, min(kw.k) as top_k
      from base b join kw on b.title ilike '%' || kw.k || '%'
     group by b.id
  ),
  cand as (
    select b.id, b.brand, b.bk, b.category, b.title, b.price, b.market, b.first_seen_at, 0 as pop_n, b.feats,
           (b.category in (select c from cats) or (select v from anycat)) as own,
           (b.bk not in (select b from known) and b.brand <> '') as new_brand,
           coalesce(tf.fs, 0) as fs, coalesce(kh.kh, 0) as kh, kh.top_k, tf.top_f
      from base b left join tf on tf.id = b.id left join kh on kh.id = b.id
     where b.id not in (select id from sim_kept)
  ),
  scored as (
    select c.*,
           c.fs + 3 * c.kh
           + 3.0 * exp(-extract(epoch from now() - c.first_seen_at) / 86400.0 / 7)   -- newer finds rank higher
           + case when c.market is not null and c.price is not null and c.market > c.price * 1.15 then 1 else 0 end
           - case when (select p from cap) is not null and c.price > (select p from cap) then 2 else 0 end
           + (abs(hashtext(c.id::text || current_date::text)) % 100) / 100.0 as score,
           (c.fs > 0.75 or c.kh > 0) as matched
      from cand c
  ),
  varied as (
    select s.*,
           s.score - 1.5 * (row_number() over (partition by s.bk order by s.score desc) - 1)
                   - 0.4 * (row_number() over (partition by s.category order by s.score desc) - 1) as adj
      from scored s
     where s.fs > -2
  ),
  -- Taste matches: at most two from any one brand, so one house can't take over the row.
  main as (select m.*, row_number() over (order by m.adj desc) as r from (
             select v.*, row_number() over (partition by v.bk order by v.adj desc) as mb
               from varied v where v.matched and v.own and not v.new_brand) m where m.mb <= 2),
  -- Discover: brands they've never come across. In their categories, ranked by how much they share with their taste;
  -- from a neighboring category only when it shares a detail they like. One per brand.
  disc_all as (
    select v.*, row_number() over (partition by v.bk order by v.adj desc) as rb
      from varied v
     where (v.own and v.new_brand
            -- New brands in their category only when they share more than the category: one of their keywords, or
            -- a detail or brand they like. "Collectibles" alone let vinyl records into a Funko hunter's feed.
            and (v.category not in ('collectibles', 'other')   -- sneakers are sneakers; "collectibles" spans Funko to vinyl records
                 or v.kh > 0 or v.top_f like 't:%' or v.top_f like 'b:%'
                 -- Someone just starting (no keywords yet, nothing they've liked) still gets a full feed to learn from.
                 or not exists (select 1 from kw) or not exists (select 1 from taste t where t.f not like 'c:%' and t.w > 0.75)))
        -- From a neighboring category: shares a detail they like, or comes from a brand they like.
        or (not v.own and (v.top_f like 't:%' or v.top_f like 'b:%') and v.fs > 0.75)
  ),
  explore as (select d.*, row_number() over (order by d.own desc, d.adj desc) as r from disc_all d where d.rb = 1),
  -- Your scout finds lead. With plenty of finds, the 5 strongest new ones are left to Today's Drop.
  top_new as (
    select f.id from public.finds f join public.listings l on l.id = f.listing_id
     where f.user_id = uid and f.status = 'open' and not (l.tags && array['intel', 'search'])
       and (select count(*) from public.finds x where x.user_id = uid and x.status in ('open', 'liked')) > 12
     order by f.score desc, f.created_at desc limit 5
  ),
  yours as (
    select y.id, y.r, y.find_id from (
      select f.listing_id as id, f.id as find_id,
             row_number() over (order by (f.status = 'liked') desc, f.score desc, f.created_at desc) as r
        from public.finds f join public.listings l on l.id = f.listing_id
       where f.user_id = uid and f.status in ('open', 'liked') and l.image_url is not null and not (l.tags && array['intel', 'search'])
         and l.last_seen_at > now() - interval '21 days'   -- old finds stay in Finds, not in the feed
         and f.id not in (select id from top_new)) y
  ),
  feed as (
    select y.id, y.r * 4 - 3.0 as pos, 'yours' as kind, y.find_id, 'From your scouts' as reason from yours y
    union all
    select s.id, s.r * 4 - 2.0, 'similar', null::uuid, case when s.seed is null then 'Like something you saved'
          else 'Like your ' || left(s.seed, 40) || case when length(s.seed) > 40 then '…' else '' end end
      from sim_kept s
    union all
    select m.id, m.r * 4 - 1.0, 'match', null::uuid,
           case when m.top_k is not null then 'Matches "' || m.top_k || '"'
                when m.top_f like 'b:%' and m.brand <> '' then 'Because you like ' || m.brand
                when m.top_f like 't:%' then 'More ' || substr(m.top_f, 3)
                else 'For your ' || m.category || ' taste' end
      from main m
    union all
    select e.id, e.r * 4 + 0.0, 'explore', null::uuid,
           case when not e.own and e.top_f like 'b:%' then 'From ' || e.brand || ', a house you love'
                when e.top_f like 't:%' then 'New to you · ' || substr(e.top_f, 3) || ', like you love'
                when not e.own then 'Discover · goes with your ' || (select string_agg(c, ' & ') from cats)
                else 'New to you · ' || e.brand end
      from explore e
  ),
  -- One card per product across the whole feed (two stores, or two listings of one store, are one product). Titles
  -- are compared on the product's own words, without the brand: "Farmacia SS. Annunziata Malenuvole" and "… Urbex"
  -- are different scents, "Oud e Rosa Nera" and "Oud e Rosa Nera (100ml)" are the same.
  feed_w as (
    select f.*, l.model_wf as mwf, l.model_wa as mwa, l.brand_k as bk
      from (select * from feed order by pos limit lim * 2) f join public.listings l on l.id = f.id
  ),
  feed_u as (
    select w.* from feed_w w
     where not exists (select 1 from feed_w o where o.pos < w.pos
                        and (o.bk = w.bk or o.bk = '' or w.bk = '')
                        and (w.mwf && o.mwa or o.mwf && w.mwa)
                        and (public.words_overlap(w.mwf, o.mwa) >= 0.75 or public.words_overlap(o.mwf, w.mwa) >= 0.75))
  )
  select jsonb_build_object('listing', to_jsonb(l), 'reason', f.reason, 'kind', f.kind, 'find_id', f.find_id)
    from (select * from feed_u order by pos limit lim) f
    join public.listings l on l.id = f.id
   order by f.pos;
end $function$;

create or replace function public.nice_title(t text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  w text;
  out text[] := '{}';
begin
  -- Only titles written in capitals (no lowercase letters, at least one 4-letter run of capitals).
  if t is null or t ~ '[a-z]' or t !~ '[A-Z]{4}' then return t; end if;
  foreach w in array regexp_split_to_array(t, ' ') loop
    if w ~ '[0-9]'
       or upper(regexp_replace(w, '[^A-Za-z]', '', 'g')) in ('OG','SP','SB','GS','PS','TD','BP','NB','II','III','IV','LX','XL','XS','XXL','UK','US','EU','USA','NY','NYC','LA','KD','GT','QS','PE','SE','LE','TR','GTX','NRG','ACG','ALD','UNC','SNS','CDG','PSA','BGS','CGC','MLB','NBA','NFL','NHL','WNBA','NCAA','UCLA','KAWS','BAPE','DSM','ASAP','MSCHF','YSL','LV','CK','DKNY','APC','BBC','ICECREAM') then
      out := out || (case when w = 'X' then 'x' else w end);
    else
      out := out || replace(replace(initcap(w), '''S', '''s'), '''T', '''t');
    end if;
  end loop;
  return array_to_string(out, ' ');
end $$;

create or replace function public.listing_nice_title() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  new.title := public.nice_title(new.title);
  return new;
end $$;
revoke all on function public.listing_nice_title() from public, anon, authenticated;
drop trigger if exists listings_nice_title on public.listings;
create trigger listings_nice_title before insert or update of title on public.listings
  for each row execute function public.listing_nice_title();

update public.listings set title = public.nice_title(title) where title is distinct from public.nice_title(title);
