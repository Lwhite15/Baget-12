-- Trending in your world, tightened: your scouts' words only open up broad categories ("other", "collectibles"), so a
-- word like "black" or "metal" no longer pulls in a whole other category; cousins rank after your own categories.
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
    select listing_id from public.finds where user_id = uid and status in ('passed', 'removed')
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
  titled0 as (
    select s.*, l.title, public.brand_key(l.brand) as bk,
           public.title_words(l.title, true) as twf, public.title_words(l.title, false) as twa,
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
     where (cardinality(my_cats) = 0 and cardinality(my_words) = 0)
        or (t.category not in ('other', 'collectibles') and (t.category = any(my_cats) or t.category = any(near_cats)))
        or (t.bk <> '' and t.bk = any(my_brands))
        -- Your scouts' words only open up broad categories (a "metal" or "black" in a watch title isn't your world).
        or (t.word_fit and t.category in ('other', 'collectibles'))
  ),
  unique_p as (
    select t.* from titled t
     where not exists (select 1 from titled o
                        where (o.fscore > t.fscore or (o.fscore = t.fscore and o.id < t.id))
                          and (((o.bk = t.bk or o.bk = '' or t.bk = '')
                                and (public.words_overlap(t.twf, o.twa) >= 0.6 or public.words_overlap(o.twf, t.twa) >= 0.6))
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
