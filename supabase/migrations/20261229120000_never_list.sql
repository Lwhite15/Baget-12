-- "No Jordans" means none. What someone rules out in their own words (at setup or in chat) is kept on the scout as its
-- "never" list and checked against a listing's title and brand: in every hunt, and here in For You. Before, it was only a
-- learned word compared with a listing's exact tags, so "Air Jordan 1" by Nike got past "jordans".
alter table public.agents add column if not exists never text[] not null default '{}';

-- "jordans" matches Jordan or Jordans as whole words; "field watches" matches Field Watch. Letters and digits only.
create or replace function public.never_pattern(p text) returns text
language sql immutable parallel safe set search_path = public, pg_temp as $$
  select case when length(w) < 3 then null else '\m' || replace(w, ' ', '[^[:alnum:]]+') || '(s|es)?\M' end
    from (select regexp_replace(btrim(regexp_replace(lower(coalesce(p, '')), '[^[:alnum:]]+', ' ', 'g')), '(ch|sh|x|ss)es$|([^s])s$', '\1\2') as w) x
$$;

-- One row per ruled-out thing: the category it's about, and the categories this person's other scouts hunt (a sneaker
-- scout's "no Jordans" doesn't touch what a trading card scout looks for). Skipped if any scout of theirs asks for it.
create or replace function public.nevers_for(uid uuid) returns table (c text, others text[], re text)
language sql stable security definer set search_path = public, pg_temp as $$
  select a.mission_category,
         coalesce((select array_agg(b.mission_category) from public.agents b where b.user_id = uid and b.id <> a.id and b.mission_category is not null), '{}'),
         public.never_pattern(n)
    from public.agents a cross join lateral unnest(a.never) n
   where a.user_id = uid and public.never_pattern(n) is not null
     and not exists (select 1 from public.agents b where b.user_id = uid and public.asked_words(b) ~ public.never_pattern(n))
$$;
revoke all on function public.never_pattern(text), public.nevers_for(uuid) from public, anon, authenticated;
grant execute on function public.never_pattern(text), public.nevers_for(uuid) to service_role;

do $$
declare
  def text := pg_get_functiondef('public.for_you_build(int)'::regprocedure);
  a1 constant text := '  base0 as materialized (';
  a2 constant text := $o$       and not exists (select 1 from hidden h where h.listing_id = l.id)
       -- Kids' sizes$o$;
begin
  if position(a1 in def) = 0 or position(a2 in def) = 0 then raise exception 'for_you_build is not the version this expects'; end if;
  def := replace(def, a1, $n$  -- What they've ruled out in their own words.
  nevers as materialized (select * from public.nevers_for(uid)),
$n$ || a1);
  def := replace(def, a2, $n$       and not exists (select 1 from hidden h where h.listing_id = l.id)
       and not exists (select 1 from nevers n where (l.category = n.c or l.category <> all (n.others)) and (l.title || ' ' || l.brand) ~* n.re)
       -- Kids' sizes$n$);
  execute def;
end $$;
revoke all on function public.for_you_build(int) from public, anon, authenticated;
