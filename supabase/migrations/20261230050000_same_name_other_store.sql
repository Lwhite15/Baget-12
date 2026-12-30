-- The same product from two stores under slightly different names showed up twice in a row on Today (Dec 29: Nasomatto
-- Black Afgano). The word comparison counted the brand, "30ml" and "Flacon" as differences. This adds an exact match on
-- what's left once those are gone, so different colors, models and strengths (parfum vs toilette) still count as different.

create or replace function public.product_core(t text, b text) returns text[]
language sql immutable parallel safe set search_path to 'public', 'pg_temp' as $$
  select coalesce(array_agg(distinct w order by w), '{}')
    from regexp_split_to_table(regexp_replace(lower(coalesce(t, '')), '[0-9]+([.,][0-9]+)?\s*(ml|fl\.?\s*oz|oz)\M', ' ', 'g'), '[^[:alnum:]]+') w
   where w <> ''
     and w not in ('the', 'and', 'for', 'with', 'of', 'de', 'by', 'a', 's', 'in', 'new', 'mens', 'men', 'women', 'womens', 'unisex',
                   'eau', 'parfum', 'edp', 'perfume', 'fragrance', 'spray', 'flacon', 'bottle', 'box', 'fl', 'oz', 'ml',
                   'authentic', 'official', 'shoe', 'shoes', 'sneaker', 'sneakers')
     and w <> all (regexp_split_to_array(lower(coalesce(b, '')), '[^[:alnum:]]+'))
$$;

create or replace function public.record_finds(p_agent uuid, p_finds jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  core text[];
  cat text;
begin
  select * into ag from public.agents where id = p_agent;
  if not found then return 0; end if;
  -- Up to 20 of the best new finds per scout per day (Pro: 40); untouched ones clear after 3 days.
  cap := case when public.is_pro(ag.user_id) then 40 else 20 end;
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
    -- Same brand and the same exact product code (a LEGO set number, a style code like U990TW4): the same product.
    continue when cardinality(public.product_codes((select title from public.listings where id = lid))) > 0 and exists (
      select 1 from public.finds x join public.listings lx on lx.id = x.listing_id
       where x.user_id = ag.user_id and x.listing_id <> lid and x.created_at > now() - interval '60 days'
         and lx.brand_k = coalesce(bk, '')
         and public.product_codes(lx.title) && public.product_codes((select title from public.listings where id = lid)));
    -- Same brand and the same name once the brand, size and packaging words are gone ("Nasomatto Black Afgano Extrait de
    -- Parfum" and "Black Afgano Extrait de Parfum 30ml Flacon"). A find whose page died doesn't block a live one.
    select public.product_core(title, brand), category into core, cat from public.listings where id = lid;
    continue when cardinality(core) > 0 and coalesce(bk, '') <> '' and exists (
      select 1 from public.finds x join public.listings lx on lx.id = x.listing_id
       where x.user_id = ag.user_id and x.listing_id <> lid and x.status <> 'removed'
         and lx.brand_k = bk and lx.category = cat and public.product_core(lx.title, lx.brand) = core);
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
end $function$;

revoke all on function public.product_core(text, text) from public, anon, authenticated;
grant execute on function public.product_core(text, text) to service_role;
