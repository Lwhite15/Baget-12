-- For You still took 13 s for one account whose passed finds are almost all one brand (307,000 same-brand pairs to
-- compare, ~26 µs each in SQL). Listings now also keep their product words as sorted integer hashes, and the
-- same-product rule (same_words) runs on them with intarray's compiled set operations: same rule, much faster.
-- "Comparable" pairs are also scored first, so only promising ones get their titles compared.
create extension if not exists intarray with schema extensions;

-- Product words as sorted, distinct hashes; and just the words with a digit (model numbers, sizes).
create or replace function public.word_hashes(w text[]) returns int[]
language sql immutable parallel safe set search_path = public as $$
  select coalesce(array_agg(distinct hashtext(x) order by hashtext(x)), '{}') from unnest(w) x
$$;
create or replace function public.digit_hashes(w text[]) returns int[]
language sql immutable parallel safe set search_path = public as $$
  select coalesce(array_agg(distinct hashtext(x) order by hashtext(x)), '{}') from unnest(w) x where x ~ '[0-9]'
$$;

alter table public.listings
  add column if not exists title_h int[] generated always as (public.word_hashes(public.product_words(title))) stored,
  add column if not exists title_dh int[] generated always as (public.digit_hashes(public.product_words(title))) stored;

-- same_words on hashes: most words shared both ways (70% of each side, 85% of one), and not each side carrying a
-- number the other lacks ("Air Max 90" vs "Air Max 95").
create or replace function public.same_hashes(a int[], ad int[], b int[], bd int[]) returns boolean
language sql immutable parallel safe set search_path = public, extensions as $$
  select cardinality(a) > 0 and cardinality(b) > 0
     and least(extensions.icount(extensions._int_inter(a, b))::numeric / cardinality(a),
               extensions.icount(extensions._int_inter(a, b))::numeric / cardinality(b)) >= 0.7
     and greatest(extensions.icount(extensions._int_inter(a, b))::numeric / cardinality(a),
                  extensions.icount(extensions._int_inter(a, b))::numeric / cardinality(b)) >= 0.85
     and not (extensions.icount(extensions.intset_subtract(ad, b)) > 0 and extensions.icount(extensions.intset_subtract(bd, a)) > 0)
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
    select distinct pl.brand_k as b, pl.title_h as h, pl.title_dh as dh
      from public.finds px join public.listings pl on pl.id = px.listing_id
     where px.user_id = uid and px.status in ('passed', 'removed')
  ),
  base0 as materialized (
    select l.id, l.brand, l.category, l.title, l.price, l.market, l.first_seen_at, l.traits,
           array['b:' || l.brand_k, 'c:' || l.category] || coalesce(array(select 't:' || lower(x) from unnest(l.traits) x), '{}') as feats,
           l.brand_k as bk, l.title_h as th, l.title_dh as tdh,
           l.title_wf as twf, l.title_wa as twa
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
    select b0.*, b0.bk in (select b from gone) as check_gone from base0 b0
  ),
  -- Matched by brand first (a hash join), so each candidate only meets the passed finds of its own brand.
  twins as (
    select distinct b1.id from base1 b1 join gone g on g.b = b1.bk
     where b1.check_gone and g.h && b1.th and public.same_hashes(g.h, g.dh, b1.th, b1.tdh)
  ),
  base as (
    select b1.id, b1.brand, b1.bk, b1.category, b1.title, b1.price, b1.market, b1.first_seen_at, b1.traits, b1.feats, b1.twf, b1.twa
      from base1 b1
     where b1.id not in (select id from twins)
  ),
  -- The finds that seed "comparable": liked ones first, then the newest.
  seeds as (
    select l.id, l.category, l.brand_k as b, l.traits, l.price, l.title,
           l.title_wf as twf, l.title_wa as twa
      from public.finds f join public.listings l on l.id = f.listing_id
     where f.user_id = uid and f.status in ('open', 'liked', 'acquired') and not (l.tags && array['intel', 'search'])
     order by (f.status <> 'open') desc, f.created_at desc
     limit 25
  ),
  -- Scored first (brand, shared details, price), then only promising pairs get their titles compared.
  sim_pre as materialized (
    select b.id, s.title as seed, b.twf, b.twa, s.twf as stwf, s.twa as stwa,
           (case when s.b <> '' and b.bk = s.b then 2 else 0 end)
           + (select count(*) from unnest(b.traits) x where lower(x) in (select lower(y) from unnest(s.traits) y))
           + (case when s.price > 0 and b.price between s.price * 0.6 and s.price * 1.6 then 1 else 0 end) as pts,
           (case when s.b <> '' and b.bk = s.b then 2 else 0 end)
           + (select count(*) from unnest(b.traits) x where lower(x) in (select lower(y) from unnest(s.traits) y)) as pts_core
      from base b join seeds s on s.category = b.category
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
  sim_ranked as (
    -- At most 2 from any one brand, spread out: brand's best first, then the next brand's best.
    select s.id, s.seed, s.pts, row_number() over (order by s.rb, s.pts desc, s.id) as r from sim_titled s
     where s.rb <= 2 and not exists (select 1 from sim_titled o where (o.pts > s.pts or (o.pts = s.pts and o.id < s.id))
                         and s.twf && o.twa and public.words_overlap(s.twf, o.twa) >= 0.6)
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
end $$;

create or replace function public.record_finds(p_agent uuid, p_finds jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare
  ag public.agents;
  f jsonb;
  fid uuid;
  lid uuid;
  n int := 0;
  cap int;
  today int;
  noted int := 0;
  notes_today int;
  bk text;
  th int[];
  tdh int[];
begin
  select * into ag from public.agents where id = p_agent;
  if not found then return 0; end if;
  cap := case when public.is_pro(ag.user_id) then 60 else 30 end;
  select count(*) into today from public.finds where agent_id = ag.id and created_at > now() - interval '24 hours';
  select count(*) into notes_today from public.notes
   where agent_id = ag.id and find_id is not null and created_at > now() - interval '24 hours';
  for f in select x from jsonb_array_elements(case when jsonb_typeof(p_finds) = 'array' then p_finds else '[]'::jsonb end) x
            order by coalesce((x ->> 'score')::int, 0) desc loop
    exit when today + n >= cap;
    lid := (f ->> 'listing_id')::uuid;
    -- The same product from another store counts as already shown (passed, liked or still open): skip it.
    -- Finds saved earlier in this same batch count too (they're already in the table).
    select brand_k, title_h, title_dh into bk, th, tdh from public.listings where id = lid;
    continue when exists (
      select 1 from public.finds x join public.listings lx on lx.id = x.listing_id
       where x.user_id = ag.user_id and x.listing_id <> lid
         and lx.brand_k = coalesce(bk, '') and lx.title_h && th and public.same_hashes(lx.title_h, lx.title_dh, th, tdh));
    insert into public.finds (user_id, agent_id, listing_id, score, why)
    values (ag.user_id, ag.id, lid, (f ->> 'score')::int, coalesce(public.jsonb_texts(f -> 'why'), '{}'))
    on conflict (user_id, listing_id) do nothing
    returning finds.id into fid;
    if fid is not null then
      n := n + 1;
      if f ? 'note' and noted < 2 and notes_today + noted < 4 and coalesce((f ->> 'score')::int, 0) >= 60 then
        insert into public.notes (user_id, agent_id, sender_name, kind, body, find_id, held_for_morning)
        values (ag.user_id, ag.id, ag.name, f -> 'note' ->> 'kind', left(f -> 'note' ->> 'body', 500), fid,
                coalesce((f -> 'note' ->> 'held')::boolean, false));
        noted := noted + 1;
      end if;
    end if;
    fid := null;
  end loop;
  update public.agents set last_swept_at = now() where id = ag.id;
  return n;
end $$;
