-- "Should I get this?": ask anyone about a find. A friend on Baget votes in the app; anyone else votes on
-- shopbaget.com/v/?c=<code>, no account. Links last 7 days. The asker shows as a first name only; the page never shows
-- budgets, scouts, sizes or who else voted.

create table if not exists public.asks (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique default substr(translate(encode(decode(replace(gen_random_uuid()::text, '-', ''), 'hex'), 'base64'), '+/', '-_'), 1, 12),
  user_id     uuid not null references public.profiles (id) on delete cascade,
  listing_id  uuid not null references public.listings (id) on delete cascade,
  to_users    uuid[] not null default '{}',
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '7 days'
);
create index if not exists asks_user_idx on public.asks (user_id, created_at desc);
create index if not exists asks_to_idx on public.asks using gin (to_users);
create index if not exists asks_listing_idx on public.asks (listing_id);

create table if not exists public.ask_votes (
  id          uuid primary key default gen_random_uuid(),
  ask_id      uuid not null references public.asks (id) on delete cascade,
  voter_id    uuid references public.profiles (id) on delete cascade,   -- a friend voting in the app
  voter_key   text,                                                     -- or a random id kept in one browser
  name        text not null default '' check (char_length(name) <= 24),
  yes         boolean not null,
  why         text not null default '' check (char_length(why) <= 140),
  created_at  timestamptz not null default now(),
  check ((voter_id is null) <> (voter_key is null)),
  unique (ask_id, voter_id),
  unique (ask_id, voter_key)
);

-- Everything goes through the functions below.
alter table public.asks enable row level security;
alter table public.ask_votes enable row level security;
revoke all on public.asks, public.ask_votes from public, anon, authenticated;
grant all on public.asks, public.ask_votes to service_role;

create or replace function public.first_name(p uuid) returns text language sql stable security definer set search_path = public as $$
  -- Never an email address or a whole name.
  select left(case when coalesce(btrim(display_name), '') = '' or display_name like '%@%' then handle
                   else split_part(btrim(display_name), ' ', 1) end, 24)
    from public.profiles where id = p
$$;
revoke all on function public.first_name(uuid) from public, anon, authenticated;
grant execute on function public.first_name(uuid) to service_role;

-- What strangers type: one line, no links or handles to follow.
create or replace function public.clean_said(p text, n int) returns text language sql immutable set search_path = public as $$
  select left(btrim(regexp_replace(regexp_replace(coalesce(p, ''),
    '(https?://\S+|www\.\S+|\S+@\S+|@\S+|\m[a-z0-9-]+\.(com|net|org|io|co|app|xyz|ru|cn|info|biz|me|ly|gg|link|shop|site|online|top)\M\S*)', '', 'gi'),
    '[[:cntrl:]\s]+', ' ', 'g')), n)
$$;
revoke all on function public.clean_said(text, int) from public, anon, authenticated;
grant execute on function public.clean_said(text, int) to service_role;

-- Ask about a listing. Asking again about the same one within its 7 days gives the same link and adds the new friends.
create or replace function public.create_ask(p_listing uuid, p_to uuid[] default '{}')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  a public.asks;
  pals uuid[];
  fresh uuid[];
  t text;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('ask' || me::text, 0));
  select left(title, 80) into t from public.listings l
   where l.id = p_listing and not (l.tags && array['intel', 'search'])
     and ('catalog' = any(l.tags) or exists (select 1 from public.finds f where f.listing_id = l.id and f.user_id = me)
          or exists (select 1 from public.listing_seen s where s.listing_id = l.id and s.user_id in (me, '0a99e1e0-5eed-4d3e-8a00-00000000d3e0')));
  if t is null then raise exception 'not_found' using errcode = 'P0002'; end if;
  select coalesce(array_agg(distinct u), '{}') into pals from unnest(p_to[1:20]) u
   where u <> me and public.are_friends(me, u) and not public.is_blocked(me, u);

  select * into a from public.asks where user_id = me and listing_id = p_listing and expires_at > now() order by created_at desc limit 1;
  if not found then
    if (select count(*) from public.asks where user_id = me and created_at > now() - interval '1 day') >= 30 then
      raise exception 'That''s a lot of asking for one day. Try again tomorrow.' using errcode = 'P0001';
    end if;
    delete from public.asks where user_id = me and expires_at < now() - interval '30 days';
    insert into public.asks (user_id, listing_id) values (me, p_listing) returning * into a;
  end if;
  select coalesce(array_agg(u), '{}') into fresh from unnest(pals) u where u <> all (a.to_users);
  if cardinality(fresh) > 0 then
    update public.asks set to_users = to_users || fresh where id = a.id;
    insert into public.notes (user_id, friend_id, sender_name, kind, body)
      select u, me, public.display_label(me), 'friend', left(public.first_name(me) || ' wants to know: should I get the ' || t || '?', 500) from unnest(fresh) u;
  end if;
  return jsonb_build_object('id', a.id, 'code', a.code, 'expires_at', a.expires_at, 'sent', cardinality(fresh));
end $$;

-- What you asked, with the votes so far. An ask stays for 30 days after it closes.
create or replace function public.my_asks()
returns setof jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', a.id, 'code', a.code, 'listing', to_jsonb(l), 'created_at', a.created_at, 'expires_at', a.expires_at,
           'open', a.expires_at > now(), 'sent_to', cardinality(a.to_users),
           'yes', (select count(*) from public.ask_votes v where v.ask_id = a.id and v.yes),
           'total', (select count(*) from public.ask_votes v where v.ask_id = a.id),
           'votes', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'yes', v.yes, 'why', v.why, 'friend_id', v.voter_id,
                       'name', case when v.voter_id is not null then public.first_name(v.voter_id) else v.name end) order by v.created_at desc)
                      from (select * from public.ask_votes x where x.ask_id = a.id
                             and (x.voter_id is null or not public.is_blocked(a.user_id, x.voter_id)) order by x.created_at desc limit 50) v), '[]'))
    from public.asks a join public.listings l on l.id = a.listing_id
   where a.user_id = auth.uid() and a.expires_at > now() - interval '30 days'
   order by a.created_at desc limit 20
$$;

-- Friends asking you, not answered yet.
create or replace function public.asks_for_me()
returns setof jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', a.id, 'friend_id', a.user_id, 'name', public.first_name(a.user_id), 'listing', to_jsonb(l), 'created_at', a.created_at)
    from public.asks a join public.listings l on l.id = a.listing_id
   where auth.uid() = any(a.to_users) and a.expires_at > now()
     and public.are_friends(auth.uid(), a.user_id) and not public.is_blocked(auth.uid(), a.user_id)
     and not exists (select 1 from public.ask_votes v where v.ask_id = a.id and v.voter_id = auth.uid())
   order by a.created_at desc limit 10
$$;

-- Tells the asker. After ten answers to one ask, the rest just show in the app.
create or replace function public.note_vote(p_ask uuid, p_friend uuid, p_who text, p_yes boolean)
returns void language sql volatile security definer set search_path = public as $$
  insert into public.notes (user_id, friend_id, sender_name, kind, body)
  select a.user_id, p_friend, p_who, 'friend', left(p_who || case when p_yes then ' says get it: ' else ' says pass: ' end || l.title, 500)
    from public.asks a join public.listings l on l.id = a.listing_id
   where a.id = p_ask and (select count(*) from public.ask_votes v where v.ask_id = p_ask) <= 10
$$;

create or replace function public.vote_ask(p_ask uuid, p_yes boolean, p_why text default '')
returns void language plpgsql volatile security definer set search_path = public as $$
declare me uuid := auth.uid(); a public.asks; n int;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into a from public.asks where id = p_ask and expires_at > now() and me = any(to_users);
  if not found or not public.are_friends(me, a.user_id) or public.is_blocked(me, a.user_id) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  insert into public.ask_votes (ask_id, voter_id, yes, why) values (p_ask, me, p_yes, public.clean_said(p_why, 140)) on conflict (ask_id, voter_id) do nothing;
  get diagnostics n = row_count;
  if n = 1 then perform public.note_vote(p_ask, me, public.first_name(me), p_yes); end if;
end $$;

-- Take a comment off your ask (the vote still counts), or stop an ask: its link and votes are gone.
create or replace function public.clear_vote_comment(p_vote uuid)
returns void language sql volatile security definer set search_path = public as $$
  update public.ask_votes v set why = '', name = '' from public.asks a where v.id = p_vote and a.id = v.ask_id and a.user_id = auth.uid()
$$;
create or replace function public.close_ask(p_ask uuid)
returns void language sql volatile security definer set search_path = public as $$
  delete from public.asks where id = p_ask and user_id = auth.uid()
$$;

-- "You and Dre would both love this": something from your own For You that fits a friend's taste too. A different friend
-- each day, and only when you both share taste.
create or replace function public.love_together()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid(); pal uuid; out jsonb;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if not coalesce((select share_taste from public.profiles where id = me), false) then return null; end if;
  select p.id into pal from public.friendships f
    join public.profiles p on p.id = case when f.requester = me then f.addressee else f.requester end
   where me in (f.requester, f.addressee) and f.status = 'accepted' and p.share_taste and not public.is_blocked(me, p.id)
     and exists (select 1 from public.agents a where a.user_id = p.id)
   order by md5(p.id::text || current_date::text) limit 1;
  if pal is null then return null; end if;
  with t as materialized (select f, sum(w) as w from public.taste_features(pal) group by f),
  mine as (
    select (r.v -> 'listing' ->> 'id')::uuid as id, r.n from (select rows from public.for_you_cache where user_id = me order by built_at desc limit 1) c,
           jsonb_array_elements(c.rows) with ordinality r(v, n) where r.v ->> 'kind' <> 'yours'
  )
  select jsonb_build_object('friend_id', pal, 'name', public.first_name(pal), 'listing', to_jsonb(l)) into out
    from mine m join public.listings l on l.id = m.id
   cross join lateral (select coalesce(sum(t.w) filter (where t.f not like 'c:%'), 0) as detail, coalesce(sum(t.w), 0) as fit from t
                        where t.f = any(array['b:' || l.brand_k, 'c:' || l.category] || array(select 't:' || lower(x) from unnest(l.traits) x))) s
   where s.detail > 0.75 and l.image_url is not null
     and not exists (select 1 from public.finds x where x.user_id = pal and x.listing_id = l.id)
     and not exists (select 1 from public.suggestions g where g.from_user = me and g.to_user = pal and g.listing_id = l.id)
     and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '), (select settings ->> 'department' from public.profiles where id = pal), l.category)
   order by s.fit desc, m.n limit 1;
  return out;
end $$;

revoke all on function public.create_ask(uuid, uuid[]), public.my_asks(), public.asks_for_me(), public.vote_ask(uuid, boolean, text),
  public.clear_vote_comment(uuid), public.close_ask(uuid), public.love_together(), public.note_vote(uuid, uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.create_ask(uuid, uuid[]), public.my_asks(), public.asks_for_me(), public.vote_ask(uuid, boolean, text),
  public.clear_vote_comment(uuid), public.close_ask(uuid), public.love_together() to authenticated, service_role;

-- ── The web page (only the "vote" function calls these, with the service key) ──

-- Finds for "how close is your taste": likes, and passes that were about taste (not size or price), newest first.
-- Only when the asker shares taste, and nothing from a scout that's hunting for someone else (it could spoil a gift).
create or replace function public.ask_taste(p_ask uuid)
returns table (id uuid, liked boolean, r bigint) language sql stable security definer set search_path = public as $$
  with x as (
    select distinct on (l.id) l.id, f.status = 'liked' as liked, f.created_at
      from public.asks a
      join public.profiles p on p.id = a.user_id and p.share_taste
      join public.finds f on f.user_id = a.user_id and f.listing_id <> a.listing_id
      join public.listings l on l.id = f.listing_id
      left join public.agents g on g.id = f.agent_id
     where a.id = p_ask and a.expires_at > now() and l.image_url is not null and not (l.tags && array['intel', 'search'])
       and (f.status = 'liked' or (f.status = 'passed' and coalesce(f.pass_reason, '') !~* '(size|price|have|later)'))
       and concat_ws(' ', g.name, g.mission_custom, g.focus) !~* '\m(gifts?|birthday|anniversary|for (my|his|her|their|a|mom|dad|him|them))\M'
     order by l.id, f.created_at desc
  ), n as (
    select x.id, x.liked, row_number() over (partition by x.liked order by x.created_at desc, x.id) as r from x
  )
  -- Up to 7, as even a mix as there is, in an order that doesn't give the answers away.
  select y.id, y.liked, row_number() over (order by md5(y.id::text || p_ask::text)) from (select * from n order by n.r, n.liked desc limit 7) y
$$;

create or replace function public.web_ask(p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('name', public.first_name(a.user_id), 'title', l.title, 'brand', l.brand, 'price', l.price, 'image', l.image_url,
           'store', l.source, 'about', left(coalesce(l.about, ''), 200), 'compare', (select count(*) from public.ask_taste(a.id)))
    from public.asks a join public.listings l on l.id = a.listing_id
   where a.code = p_code and a.expires_at > now()
$$;

create or replace function public.web_vote(p_code text, p_key text, p_yes boolean)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare a public.asks; n int;
begin
  if p_yes is null or p_key !~ '^[A-Za-z0-9-]{16,64}$' then return false; end if;
  -- One at a time per ask, so the cap holds.
  select * into a from public.asks where code = p_code and expires_at > now() for update;
  if not found then return false; end if;
  update public.ask_votes set yes = p_yes where ask_id = a.id and voter_key = p_key;   -- changed their mind
  if found then return true; end if;
  if (select count(*) from public.ask_votes where ask_id = a.id) >= 200 then return false; end if;
  insert into public.ask_votes (ask_id, voter_key, yes) values (a.id, p_key, p_yes);
  perform public.note_vote(a.id, null, 'A friend', p_yes);
  return true;
end $$;

create or replace function public.web_why(p_code text, p_key text, p_name text, p_why text)
returns boolean language sql volatile security definer set search_path = public as $$
  update public.ask_votes v set why = public.clean_said(p_why, 140), name = public.clean_said(p_name, 24)
    from public.asks a where a.code = p_code and a.expires_at > now() and v.ask_id = a.id and v.voter_key = p_key
  returning true
$$;

create or replace function public.web_compare(p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'image', l.image_url, 'price', l.price) order by t.r), '[]')
    from public.asks a cross join lateral public.ask_taste(a.id) t join public.listings l on l.id = t.id
   where a.code = p_code and a.expires_at > now()
$$;

-- p_likes: the ones the visitor liked; everything else was a pass. Only the count comes back, never which.
create or replace function public.web_match(p_code text, p_likes uuid[])
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('agreed', count(*) filter (where t.liked = (t.id = any(coalesce(p_likes, '{}')))), 'of', count(*))
    from public.asks a cross join lateral public.ask_taste(a.id) t where a.code = p_code and a.expires_at > now()
$$;

revoke all on function public.ask_taste(uuid), public.web_ask(text), public.web_vote(text, text, boolean), public.web_why(text, text, text, text),
  public.web_compare(text), public.web_match(text, uuid[]) from public, anon, authenticated;
grant execute on function public.ask_taste(uuid), public.web_ask(text), public.web_vote(text, text, boolean), public.web_why(text, text, text, text),
  public.web_compare(text), public.web_match(text, uuid[]) to service_role;

-- Deleting an account also takes that person off the asks they were sent.
create or replace function public.forget_deleted_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.shares where to_users = array[old.id];
  update public.shares set to_users = array_remove(to_users, old.id) where old.id = any(to_users);
  update public.asks set to_users = array_remove(to_users, old.id) where old.id = any(to_users);
  return old;
end $$;
revoke all on function public.forget_deleted_profile() from public, anon, authenticated;
