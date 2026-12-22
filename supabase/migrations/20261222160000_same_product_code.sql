-- Server fixes from the Dec 22 audit, part 3: the same product found at several stores showed as several finds
-- (one person had LEGO Alpine Lodge 10325 twice, a Tudor reference twice). A find is skipped when the person already
-- has one from the same brand with the same exact product code: a set number or a style code (10325, U990TW4,
-- M79000N-0002). Different models of one line (Black Bay 39 and 54) stay separate.
-- The find page already lists other stores for a product.

create or replace function public.product_codes(t text) returns text[]
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(array_agg(distinct c), '{}') from (
    select upper(m[1]) as c from regexp_matches(coalesce(t, ''), '([A-Za-z0-9]*[0-9][A-Za-z0-9-]*)', 'g') as m
  ) x
  -- A set number (5 digits: 10325), a code with a dash (IR0150-001), or a style code with 2+ letters and 3+ digits
  -- (U990TW4, SPB453J1). Not a model name (990V6, 1906R) or a year.
  where c ~ '^[0-9]{5,6}$'
     or (c ~ '-' and length(regexp_replace(c, '[^0-9]', '', 'g')) >= 4)
     or (length(c) >= 6 and length(regexp_replace(c, '[^A-Z]', '', 'g')) >= 2 and length(regexp_replace(c, '[^0-9]', '', 'g')) >= 3)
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

-- Overseas prices waiting on an exchange rate (francs, yen, Canadian and Australian dollars): the currencies to look
-- up, then the prices filled in once the rates are stored.
create or replace function public.intl_missing_rates() returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(distinct l.orig_currency), '{}') from public.listings l
   where l.price is null and l.orig_price > 0 and l.orig_currency is not null and l.orig_currency <> 'USD'
     and not exists (select 1 from public.fx_rates r where r.currency = l.orig_currency)
$$;
create or replace function public.fill_intl_prices() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int;
begin
  update public.listings l set price = round(l.orig_price * r.usd, 2)
    from public.fx_rates r
   where r.currency = l.orig_currency and l.price is null and l.orig_price > 0;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.intl_missing_rates() from public, anon, authenticated;
revoke all on function public.fill_intl_prices() from public, anon, authenticated;
grant execute on function public.intl_missing_rates() to service_role;
grant execute on function public.fill_intl_prices() to service_role;
