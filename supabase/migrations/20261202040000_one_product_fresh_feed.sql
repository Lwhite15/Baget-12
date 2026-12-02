-- One product, one card, and fresh material.
-- * Titles are compared on the product's own words (model_words: no brand words, no "extrait de parfum", no sizes):
--   "Farmacia SS. Annunziata Malenuvole" and "… Urbex" are different scents; "Oud e Rosa Nera" and
--   "Oud e Rosa Nera (100ml)" are the same; the same Chelsea shirt from three stores is one card.
-- * For You: only listings checked in the last three weeks (was 90 days), newer finds rank higher, old finds stay in
--   Finds, and the whole feed is deduplicated.
-- * Trending leaves out products you already have as finds (Today shows those).
create or replace function public.model_words(t text, brand text, filtered boolean) returns text[]
language sql immutable set search_path = public as $$
  with w as (
    select x from unnest(public.title_words(t, filtered)) x
     where x <> all (public.title_words(brand, false))
       and x not in ('extrait', 'cologne', 'spray', 'perfume', 'fragrance', 'oil', 'mens', 'womens', 'kids', 'retro',
                     'edition', 'limited', 'collection', 'authentic', 'original', 'official')
       and x !~ '^[0-9]+(ml|oz|g)$'
  )
  select case when (select count(*) from w) = 0 then public.title_words(t, filtered) else (select array_agg(x) from w) end
$$;

create or replace function public.for_you(p_limit int default 24)
returns setof jsonb language plpgsql stable security definer set search_path = public as $$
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
    select distinct public.brand_key(l.brand) as b from public.finds f join public.listings l on l.id = f.listing_id where f.user_id = uid and l.brand <> ''
    union select distinct public.brand_key(l.brand) from public.feed_reactions r join public.listings l on l.id = r.listing_id where r.user_id = uid and l.brand <> ''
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
    select distinct public.brand_key(pl.brand) as b, public.product_words(pl.title) as w
      from public.finds px join public.listings pl on pl.id = px.listing_id
     where px.user_id = uid and px.status in ('passed', 'removed')
  ),
  base0 as materialized (
    select l.id, l.brand, l.category, l.title, l.price, l.market, l.first_seen_at, l.traits,
           array['b:' || public.brand_key(l.brand), 'c:' || l.category] || coalesce(array(select 't:' || lower(x) from unnest(l.traits) x), '{}') as feats,
           public.brand_key(l.brand) as bk,
           public.title_words(l.title, true) as twf, public.title_words(l.title, false) as twa
      from public.listings l
     where l.id in (select listing_id from pool)
       and l.image_url is not null and l.url is not null
       and not (l.tags && array['intel', 'search'])
       and l.last_seen_at > now() - interval '21 days'   -- fresh: checked by a scout in the last three weeks
       and (l.category in (select c from cats) or l.category in (select c from near) or (select v from anycat))
       and not exists (select 1 from hidden h where h.listing_id = l.id)
       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '),
                                 (select settings ->> 'department' from public.profiles where id = uid), l.category)
  ),
  -- Nor the same product from another store, once they've passed on it or cleared it. Only rows from a brand they
  -- passed on get their title words checked, so this stays quick for people with hundreds of passes.
  base1 as materialized (
    select b0.*, case when b0.bk in (select b from gone) then public.product_words(b0.title) end as pw from base0 b0
  ),
  base as (
    select b1.id, b1.brand, b1.category, b1.title, b1.price, b1.market, b1.first_seen_at, b1.traits, b1.feats, b1.twf, b1.twa
      from base1 b1
     where b1.pw is null or not exists (select 1 from gone g where g.b = b1.bk and public.same_words(g.w, b1.pw))
  ),
  -- The finds that seed "comparable": liked ones first, then the newest.
  seeds as (
    select l.id, l.category, public.brand_key(l.brand) as b, l.traits, l.price, l.title,
           public.title_words(l.title, true) as twf, public.title_words(l.title, false) as twa
      from public.finds f join public.listings l on l.id = f.listing_id
     where f.user_id = uid and f.status in ('open', 'liked', 'acquired') and not (l.tags && array['intel', 'search'])
     order by (f.status <> 'open') desc, f.created_at desc
     limit 25
  ),
  sim_all as (
    select b.id, s.title as seed,
           (case when s.b <> '' and public.brand_key(b.brand) = s.b then 2 else 0 end)
           + (select count(*) from unnest(b.traits) x where lower(x) in (select lower(y) from unnest(s.traits) y))
           + (case when s.price > 0 and b.price between s.price * 0.6 and s.price * 1.6 then 1 else 0 end) as pts,
           (case when s.b <> '' and public.brand_key(b.brand) = s.b then 2 else 0 end)
           + (select count(*) from unnest(b.traits) x where lower(x) in (select lower(y) from unnest(s.traits) y)) as pts_core
      from base b join seeds s on s.category = b.category
     where (b.category in (select c from cats) or (select v from anycat))
       and public.words_overlap(s.twf, b.twa) < 0.6 and public.words_overlap(b.twf, s.twa) < 0.6
  ),
  sim as (
    -- Comparable means the same brand or a shared detail, not just the category and a similar price.
    select distinct on (id) id, seed, pts from sim_all where pts >= 2 and pts_core >= 1 order by id, pts desc
  ),
  sim_titled as (select s.*, l.title, public.brand_key(l.brand) as brand,
                        public.title_words(l.title, true) as twf, public.title_words(l.title, false) as twa,
                        row_number() over (partition by public.brand_key(l.brand) order by s.pts desc, s.id) as rb
                   from sim s join public.listings l on l.id = s.id),
  -- One of each product: the same item from two stores shows once.
  sim_ranked as (
    -- At most 2 from any one brand, spread out: brand's best first, then the next brand's best.
    select s.id, s.seed, s.pts, row_number() over (order by s.rb, s.pts desc, s.id) as r from sim_titled s
     where s.rb <= 2 and not exists (select 1 from sim_titled o where (o.pts > s.pts or (o.pts = s.pts and o.id < s.id))
                         and public.words_overlap(s.twf, o.twa) >= 0.6)
  ),
  sim_kept as (select * from sim_ranked where r <= ceil(lim / 4.0) + 2),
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
    select b.id, b.brand, b.category, b.title, b.price, b.market, b.first_seen_at, 0 as pop_n, b.feats,
           (b.category in (select c from cats) or (select v from anycat)) as own,
           (public.brand_key(b.brand) not in (select b from known) and b.brand <> '') as new_brand,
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
           s.score - 1.5 * (row_number() over (partition by public.brand_key(s.brand) order by s.score desc) - 1)
                   - 0.4 * (row_number() over (partition by s.category order by s.score desc) - 1) as adj
      from scored s
     where s.fs > -2
  ),
  -- Taste matches: at most two from any one brand, so one house can't take over the row.
  main as (select m.*, row_number() over (order by m.adj desc) as r from (
             select v.*, row_number() over (partition by public.brand_key(v.brand) order by v.adj desc) as mb
               from varied v where v.matched and v.own and not v.new_brand) m where m.mb <= 2),
  -- Discover: brands they've never come across. In their categories, ranked by how much they share with their taste;
  -- from a neighboring category only when it shares a detail they like. One per brand.
  disc_all as (
    select v.*, row_number() over (partition by public.brand_key(v.brand) order by v.adj desc) as rb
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
    select s.id, s.r * 4 - 2.0, 'similar', null::uuid, 'Like your ' || left(s.seed, 40) || case when length(s.seed) > 40 then '…' else '' end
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
    select f.*, public.model_words(l.title, l.brand, true) as mwf, public.model_words(l.title, l.brand, false) as mwa,
           public.brand_key(l.brand) as bk
      from (select * from feed order by pos limit lim * 2) f join public.listings l on l.id = f.id
  ),
  feed_u as (
    select w.* from feed_w w
     where not exists (select 1 from feed_w o where o.pos < w.pos
                        and (o.bk = w.bk or o.bk = '' or w.bk = '')
                        and (public.words_overlap(w.mwf, o.mwa) >= 0.75 or public.words_overlap(o.mwf, w.mwa) >= 0.75))
  )
  select jsonb_build_object('listing', to_jsonb(l), 'reason', f.reason, 'kind', f.kind, 'find_id', f.find_id)
    from (select * from feed_u order by pos limit lim) f
    join public.listings l on l.id = f.id
   order by f.pos;
end $$;


create or replace function public.trending(p_limit int default 8, p_category text default null)
returns setof jsonb language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  lim int := greatest(1, least(coalesce(p_limit, 8), 60));
  dept text;
  my_cats text[];
  near_cats text[];
  my_words text[];
  my_brands text[];
begin
  if uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select settings ->> 'department' into dept from public.profiles where id = uid;
  -- Your world: your scouts' categories and what you've liked, the words your scouts hunt for, and your brands.
  my_cats := array(select distinct c from (
      select a.mission_category as c from public.agents a where a.user_id = uid and not coalesce(a.paused, false)
      union select l.category from public.finds f join public.listings l on l.id = f.listing_id
       where f.user_id = uid and f.status = 'liked') x where c is not null);
  -- Cousins: neighbors of what you're into (sneakers ↔ streetwear ↔ accessories ↔ watches).
  near_cats := array(select distinct n from unnest(my_cats) c, lateral unnest(case c
      when 'sneakers' then array['apparel', 'accessories']
      when 'apparel' then array['sneakers', 'accessories']
      when 'accessories' then array['apparel', 'sneakers', 'watches']
      when 'watches' then array['accessories']
      else array[]::text[] end) n);
  my_words := array(select distinct w from public.agents a,
      lateral unnest(public.product_words(coalesce(a.mission_custom, '') || ' ' || coalesce(a.focus, '') || ' '
        || array_to_string(coalesce(a.keywords, '{}'), ' ') || ' ' || array_to_string(coalesce(a.traits, '{}'), ' '))) w
     where a.user_id = uid and not coalesce(a.paused, false) and length(w) > 2);
  my_brands := array(select distinct b from (
      select public.brand_key(m) as b from public.agents a, unnest(coalesce(a.makers, '{}')) m
       where a.user_id = uid and not coalesce(a.paused, false)
      union select public.brand_key(l.brand) from public.finds f join public.listings l on l.id = f.listing_id
       where f.user_id = uid and f.status = 'liked') x where b <> '');
  return query
  with
  recent as materialized (
    select f.listing_id, f.agent_id, f.user_id from public.finds f
     where f.created_at > now() - interval '7 days' and f.agent_id is not null
  ),
  pool as materialized (
    select l.id, l.title, l.brand, l.category, l.price, l.orig_price, l.sold_out, l.drop_at, l.last_seen_at,
           public.brand_key(l.brand) || '|' || array_to_string(array(select distinct w from unnest(public.product_words(l.title)) w order by w), ' ') as pk
      from public.listings l
     where l.last_seen_at > now() - interval '14 days'
       and l.image_url is not null and l.url is not null and l.category is not null
       and not (l.tags && array['intel', 'search'])
       and (p_category is null or l.category = p_category)
       and (l.id in (select listing_id from recent)
            or l.drop_at between now() and now() + interval '7 days'
            or (l.orig_price is not null and l.price is not null and l.orig_price > l.price * 1.1))
       and not public.is_adult(l.title || ' ' || coalesce(l.brand, ''))
       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '), dept, l.category)
  ),
  grp as (
    select p.pk,
           count(distinct r.agent_id) as scouts,
           count(distinct r.user_id) as people,
           count(distinct p.id) as stores,
           count(distinct p.id) filter (where p.sold_out) as sold_out_stores,
           max(p.orig_price - p.price) filter (where p.orig_price > p.price * 1.1) as drop_amt,
           min(p.drop_at) filter (where p.drop_at between now() and now() + interval '7 days') as release_at
      from pool p left join recent r on r.listing_id = p.id
     group by p.pk
  ),
  -- One listing stands for each product: in stock first, then the one scouts found most, then the freshest.
  lead as (
    select distinct on (p.pk) p.pk, p.id, p.category, p.sold_out
      from pool p left join (select listing_id, count(*) as n from recent group by 1) c on c.listing_id = p.id
     order by p.pk, p.sold_out, coalesce(c.n, 0) desc, p.last_seen_at desc
  ),
  hidden as (
    select listing_id from public.finds where user_id = uid   -- yours already (in Today and Finds), or passed on
    union select listing_id from public.feed_reactions where user_id = uid and action = 'dismiss'
  ),
  scored as (
    select g.*, ld.id, ld.category,
           g.scouts * 3.0 + g.people + least(g.sold_out_stores, 3) * 1.5
           + case when g.drop_amt is not null then 2 else 0 end
           + case when g.release_at is not null then 2.5 else 0 end
           + (abs(hashtext(ld.id::text || current_date::text)) % 100) / 200.0 as score   -- a little daily shuffle
      from grp g join lead ld on ld.pk = g.pk
     where ld.id not in (select listing_id from hidden)
       and (not ld.sold_out or g.release_at is not null)          -- something you can still get
       and (g.scouts >= 2 or g.release_at is not null or g.drop_amt is not null or g.sold_out_stores > 0)
  ),
  -- The same product listed under different titles ("Air Jordan 4 Retro OG Bred" and "AIR JORDAN 4 RETRO OG")
  -- shows once: the highest-scoring one stays.
  -- The products you already have as finds (any store), so Trending doesn't repeat what Today already shows you.
  mine as materialized (
    select public.brand_key(l.brand) as bk, public.model_words(l.title, l.brand, true) as twf, public.model_words(l.title, l.brand, false) as twa
      from public.finds f join public.listings l on l.id = f.listing_id
     where f.user_id = uid and f.created_at > now() - interval '30 days'
  ),
  titled0 as (
    select s.*, l.title, public.brand_key(l.brand) as bk,
           public.model_words(l.title, l.brand, true) as twf, public.model_words(l.title, l.brand, false) as twa,
           public.product_words(l.title) && my_words as word_fit
      from scored s join public.listings l on l.id = s.id
  ),
  -- Only what's in your world: your categories (broad ones like "other" need one of your scouts' words), their
  -- cousins, or your brands. Things in your own categories, brands and words rank higher. Someone with no scouts
  -- yet sees everything.
  titled as (
    select t.*,
           t.score
           + case when t.category = any(my_cats) and t.category not in ('other', 'collectibles') then 2 else 0 end
           + case when t.bk <> '' and t.bk = any(my_brands) then 2 else 0 end
           + case when t.word_fit then 1.5 else 0 end as fscore,
           -- Cousins come after your own categories, brands and words.
           case when (t.category not in ('other', 'collectibles') and t.category = any(my_cats))
                  or (t.bk <> '' and t.bk = any(my_brands))
                  or (t.word_fit and t.category in ('other', 'collectibles')) then 0 else 1 end as tier
      from titled0 t
     where not exists (select 1 from mine m where (m.bk = t.bk or m.bk = '' or t.bk = '')
                        and (public.words_overlap(t.twf, m.twa) >= 0.75 or public.words_overlap(m.twf, t.twa) >= 0.75))
       and ((cardinality(my_cats) = 0 and cardinality(my_words) = 0)
        or (t.category not in ('other', 'collectibles') and (t.category = any(my_cats) or t.category = any(near_cats)))
        or (t.bk <> '' and t.bk = any(my_brands))
        -- Your scouts' words only open up broad categories (a "metal" or "black" in a watch title isn't your world).
        or (t.word_fit and t.category in ('other', 'collectibles')))
  ),
  unique_p as (
    select t.* from titled t
     where not exists (select 1 from titled o
                        where (o.fscore > t.fscore or (o.fscore = t.fscore and o.id < t.id))
                          and (((o.bk = t.bk or o.bk = '' or t.bk = '')
                                and (public.words_overlap(t.twf, o.twa) >= 0.75 or public.words_overlap(o.twf, t.twa) >= 0.75))
                               -- Stores file the same shoe under "Nike" or "Jordan": a near-identical title is enough.
                               or public.words_overlap(t.twf, o.twa) >= 0.85 or public.words_overlap(o.twf, t.twa) >= 0.85))
  ),
  -- At most two per category lead the list, so it's a mix, not one category.
  mixed as (select s.*, row_number() over (partition by s.category order by s.fscore desc) as rc from unique_p s),
  ranked as (select m.*, row_number() over (order by m.tier, (m.rc > 2), m.fscore desc, m.id) as r from mixed m)
  select jsonb_build_object('listing', to_jsonb(l), 'rank', rk.r, 'scouts', rk.scouts, 'people', rk.people,
                            'stores', rk.stores, 'sold_out_stores', rk.sold_out_stores, 'drop', rk.drop_amt,
                            'release_at', rk.release_at)
    from ranked rk join public.listings l on l.id = rk.id
   where rk.r <= lim
   order by rk.r;
end $$;

