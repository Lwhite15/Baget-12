-- Scouts' results sometimes failed to save for people with thousands of finds ("statement timeout"): the check for
-- "same product from another store" compared each new find against every find they'd ever had. It now looks up
-- only listings of the same brand, through an index, then whether those are among their finds.
create index if not exists listings_brand_key_idx on public.listings (public.brand_key(brand));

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
    -- The same product from another store counts as already shown (passed, liked or still open): skip it.
    -- Branded: look up only that brand's listings (indexed), then whether they're in this person's finds.
    -- (Scanning every find for every candidate took seconds for people with thousands of finds.)
    select public.brand_key(brand), title into bk, ttl from public.listings where id = (f ->> 'listing_id')::uuid;
    continue when bk <> '' and exists (
      select 1 from public.listings lx join public.finds x on x.listing_id = lx.id and x.user_id = ag.user_id
       where public.brand_key(lx.brand) = bk and lx.id <> (f ->> 'listing_id')::uuid and public.same_product(lx.title, ttl));
    continue when coalesce(bk, '') = '' and exists (
      select 1 from public.finds x join public.listings lx on lx.id = x.listing_id
       where x.user_id = ag.user_id and x.listing_id <> (f ->> 'listing_id')::uuid
         and public.brand_key(lx.brand) = '' and public.same_product(lx.title, ttl));
    insert into public.finds (user_id, agent_id, listing_id, score, why)
    values (ag.user_id, ag.id, (f ->> 'listing_id')::uuid, (f ->> 'score')::int,
            coalesce(public.jsonb_texts(f -> 'why'), '{}'))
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
