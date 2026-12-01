-- Scouts' results sometimes failed to save for people with thousands of finds ("statement timeout"): the check for
-- "same product from another store" re-read and re-keyed every find they'd ever had, for every new find. Their past
-- finds are now read once per save. (The brand index from the previous attempt didn't help; it goes.)
drop index if exists public.listings_brand_key_idx;

create or replace function public.record_finds(p_agent uuid, p_finds jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare
  ag public.agents;
  f jsonb;
  fid uuid;
  n int := 0;
  cap int;
  today int;
  noted int := 0;
  notes_today int;
  bk text;
  ttl text;
  mine_ids uuid[];
  mine_bks text[];
  mine_titles text[];
begin
  select * into ag from public.agents where id = p_agent;
  if not found then return 0; end if;
  cap := case when public.is_pro(ag.user_id) then 60 else 30 end;
  select count(*) into today from public.finds where agent_id = ag.id and created_at > now() - interval '24 hours';
  select count(*) into notes_today from public.notes
   where agent_id = ag.id and find_id is not null and created_at > now() - interval '24 hours';
  -- Their past finds, read once (brand key and title), for the "same product from another store" check below.
  select coalesce(array_agg(l.id), '{}'), coalesce(array_agg(public.brand_key(l.brand)), '{}'), coalesce(array_agg(l.title), '{}')
    into mine_ids, mine_bks, mine_titles
    from public.finds x join public.listings l on l.id = x.listing_id where x.user_id = ag.user_id;
  for f in select x from jsonb_array_elements(case when jsonb_typeof(p_finds) = 'array' then p_finds else '[]'::jsonb end) x
            order by coalesce((x ->> 'score')::int, 0) desc loop
    exit when today + n >= cap;
    -- The same product from another store counts as already shown (passed, liked or still open): skip it.
    select public.brand_key(brand), title into bk, ttl from public.listings where id = (f ->> 'listing_id')::uuid;
    continue when exists (
      select 1 from unnest(mine_ids, mine_bks, mine_titles) as m(id, b, t)
       where m.b = coalesce(bk, '') and m.id <> (f ->> 'listing_id')::uuid and public.same_product(m.t, ttl));
    insert into public.finds (user_id, agent_id, listing_id, score, why)
    values (ag.user_id, ag.id, (f ->> 'listing_id')::uuid, (f ->> 'score')::int,
            coalesce(public.jsonb_texts(f -> 'why'), '{}'))
    on conflict (user_id, listing_id) do nothing
    returning finds.id into fid;
    if fid is not null then
      n := n + 1;
      -- A twin later in this same batch is skipped too.
      mine_ids := mine_ids || (f ->> 'listing_id')::uuid; mine_bks := mine_bks || coalesce(bk, ''); mine_titles := mine_titles || ttl;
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
