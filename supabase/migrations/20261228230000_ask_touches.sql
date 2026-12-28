-- Asks: a price converted from another currency says so on the page, and a friend can add why after voting in the app.
create or replace function public.web_ask(p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('name', public.first_name(a.user_id), 'title', l.title, 'brand', l.brand, 'price', l.price, 'image', l.image_url,
           'about_price', coalesce(l.orig_currency, 'USD') <> 'USD',
           'store', l.source, 'about', left(coalesce(l.about, ''), 200), 'compare', (select count(*) from public.ask_taste(a.id)))
    from public.asks a join public.listings l on l.id = a.listing_id
   where a.code = p_code and a.expires_at > now()
$$;

create or replace function public.vote_ask(p_ask uuid, p_yes boolean, p_why text default '')
returns void language plpgsql volatile security definer set search_path = public as $$
declare me uuid := auth.uid(); a public.asks; said text := public.clean_said(p_why, 140);
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into a from public.asks where id = p_ask and expires_at > now() and me = any(to_users) for update;
  if not found or not public.are_friends(me, a.user_id) or public.is_blocked(me, a.user_id) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  update public.ask_votes set yes = p_yes, why = case when said <> '' then said else why end where ask_id = p_ask and voter_id = me;
  if found then return; end if;
  insert into public.ask_votes (ask_id, voter_id, yes, why) values (p_ask, me, p_yes, said);
  perform public.note_vote(p_ask, me, public.first_name(me), p_yes);
end $$;
