-- A scout's results failed to save again ("statement timeout") for someone with 1,600 finds, mostly from one brand:
-- each new find was compared with every same-brand past find, splitting both titles into words again every time
-- (about 0.6 ms a pair, so tens of thousands of pairs took over 8 seconds).
-- Listings now keep their brand key and product words, worked out once when saved. The check reads past finds
-- through an index and only runs the full comparison on ones sharing at least one product word (a quick array test).
-- (If brand_key or product_words ever change, these columns need re-deriving: drop and re-add them.)
alter table public.listings
  add column if not exists brand_k text generated always as (public.brand_key(brand)) stored,
  add column if not exists title_w text[] generated always as (public.product_words(title)) stored;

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
  tw text[];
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
    select brand_k, title_w into bk, tw from public.listings where id = lid;
    continue when exists (
      select 1 from public.finds x join public.listings lx on lx.id = x.listing_id
       where x.user_id = ag.user_id and x.listing_id <> lid
         and lx.brand_k = coalesce(bk, '') and lx.title_w && tw and public.same_words(lx.title_w, tw));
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
