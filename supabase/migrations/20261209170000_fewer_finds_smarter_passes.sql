-- Three improvements from real usage (last 30 days: ~4,400 finds added, ~1,800 never opened, 56 liked; 51 of 61 passes
-- were "Not this product", which taught the scout nothing):
--  1. Fewer, better finds: each scout adds at most 8 new finds a day (Pro: 15), the best-scored first. Was 30 (Pro 60).
--  2. Smarter passes: "Not this product" now teaches the scout what was in it (color, material, style, notes) by
--     counting those details in agents.avoid. One pass changes nothing; the same detail passed twice starts counting
--     against similar products, and liking something with that detail takes the count back down.
--  (3, the morning text that leads with today's best pick, is in the push function.)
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
  -- Fewer, better: a handful of the best new finds per scout per day (Pro scouts a few more), not dozens nobody opens.
  cap := case when public.is_pro(ag.user_id) then 15 else 8 end;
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

alter table public.agents add column if not exists avoid jsonb not null default '{}'::jsonb;
alter table public.agents drop constraint if exists agents_avoid_check;
alter table public.agents add constraint agents_avoid_check check (jsonb_typeof(avoid) = 'object' and pg_column_size(avoid) <= 4096);

-- The style details in a product's title and tags that a pass or a like can teach (same list as match.ts).
create or replace function public.style_details(p_title text, p_traits text[] default '{}')
returns text[] language sql immutable set search_path = public as $$
  with hay as (select ' ' || regexp_replace(lower(coalesce(p_title, '') || ' ' || array_to_string(coalesce(p_traits, '{}'), ' ')), '[^a-z0-9-]+', ' ', 'g') || ' ' as h)
  select coalesce(array_agg(distinct case when w = 'gray' then 'grey' else w end order by case when w = 'gray' then 'grey' else w end), '{}')
    from unnest(array['black','white','red','blue','green','pink','purple','yellow','orange','brown','beige','cream','grey','gray','navy','olive','tan','gold','silver','burgundy','camo','neon','multicolor','leather','suede','canvas','mesh','knit','nylon','denim','wool','cotton','fleece','velvet','patent','gore-tex','rubber','titanium','ceramic','linen','corduroy','sherpa','cashmere','chunky','slim','oversized','cropped','high-top','low-top','platform','retro','vintage','minimalist','graphic','logo','distressed','tie-dye','floral','striped','plaid','sporty','puffer','quilted','hooded','slip-on','boots','sandals','clogs','loafers','oud','vanilla','rose','musk','amber','citrus','tobacco','patchouli','sandalwood','vetiver','lavender','jasmine','coffee','gourmand','aquatic','powdery','smoky','sweet','fruity','woody','spicy','leathery','incense','cherry','coconut','chronograph','diver','dress watch','quartz','automatic','gmt','field watch','smartwatch','skeleton']) w, hay
   where position(' ' || w || ' ' in h) > 0
$$;

create or replace function public.learn_from_reaction() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  l public.listings;
  ag public.agents;
  d text;
  av jsonb;
  step int;
begin
  if new.agent_id is null or new.status is not distinct from old.status then return new; end if;
  if new.status = 'passed' and coalesce(new.pass_reason, '') ~* '(product|style)' then step := 1;
  elsif new.status in ('liked', 'acquired') then step := -1;
  else return new; end if;
  select * into l from public.listings where id = new.listing_id;
  select * into ag from public.agents where id = new.agent_id;
  if l.id is null or ag.id is null then return new; end if;
  av := coalesce(ag.avoid, '{}'::jsonb);
  foreach d in array public.style_details(l.title, l.traits) loop
    -- Never learn to avoid something they asked for or have gone for.
    if step > 0 and (coalesce((ag.learned ->> d)::int, 0) > 0
                     or exists (select 1 from unnest(ag.keywords || ag.traits) k where lower(k) like '%' || d || '%')) then continue; end if;
    av := case when coalesce((av ->> d)::int, 0) + step <= 0 then av - d
               else jsonb_set(av, array[d], to_jsonb(least(3, coalesce((av ->> d)::int, 0) + step))) end;
  end loop;
  if av is distinct from ag.avoid then update public.agents set avoid = av where id = ag.id; end if;
  return new;
end $$;
revoke all on function public.learn_from_reaction() from public, anon, authenticated;
drop trigger if exists learn_from_reaction on public.finds;
create trigger learn_from_reaction after update of status on public.finds for each row execute function public.learn_from_reaction();
