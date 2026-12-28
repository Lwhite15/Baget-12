-- A lighter first For You build.
-- With more than 2,000 candidates, only the ones that best fit the person's taste (brands and details they like, newer
-- first) go through the slow steps. Up to 2,000, nothing changes. Measured on 40 accounts: slowest 2.2 s -> 0.8 s,
-- 18-24 of 24 picks unchanged (nearly always 22+).
do $$
declare
  def text := pg_get_functiondef('public.for_you_build(int)'::regprocedure);
  at_base constant text := '  base0 as materialized (';
  old_from constant text := $o$l.id in (select listing_id from pool)
       and l.image_url is not null and l.url is not null
       and not (l.tags && array['intel', 'search'])
       and l.last_seen_at > now() - interval '21 days'   -- fresh$o$;
  new_from constant text := $n$l.id in (select id from light)
       and l.last_seen_at > now() - interval '21 days'   -- fresh$n$;
  steps constant text := $s$  -- Everything that could be shown, by the quick checks only.
  light0 as materialized (
    select l.id, l.category, l.first_seen_at, l.brand_k, l.traits from public.listings l
     where l.id in (select listing_id from pool)
       and l.image_url is not null and l.url is not null and not (l.tags && array['intel', 'search'])
       and l.last_seen_at > now() - interval '21 days'
       and (l.category in (select c from cats) or l.category in (select c from near) or (select v from anycat))
       and not exists (select 1 from hidden h where h.listing_id = l.id)
  ),
  big as materialized (select count(*) > 2000 as yes from light0),
  fit as materialized (
    select x.id, sum(t.w) as w from (
      select l0.id, 't:' || lower(z) as f from light0 l0 cross join lateral unnest(l0.traits) z where (select yes from big)
      union select l0.id, 'b:' || l0.brand_k from light0 l0 where (select yes from big)) x
      join taste t on t.f = x.f group by x.id
  ),
  -- A very big pile is cut to the best fits: most of the room for what they hunt, 150 for each neighbor category.
  light as materialized (
    select l0.id from light0 l0 where not (select yes from big)
    union all
    select x.id from (
      select l0.id, l0.category in (select c from cats) as own,
             row_number() over (partition by l0.category order by coalesce(fit.w, 0)
                                + 3.0 * exp(-extract(epoch from now() - l0.first_seen_at) / 604800.0) desc, l0.id) as r
        from light0 l0 left join fit on fit.id = l0.id where (select yes from big)) x
     where x.r <= case when x.own then greatest(300, 1800 / greatest(1, (select count(*) from cats))) else 150 end
  ),
$s$;
begin
  if position(at_base in def) = 0 or position(old_from in def) = 0 then raise exception 'for_you_build is not the version this expects'; end if;
  execute replace(replace(def, at_base, steps || at_base), old_from, new_from);
end $$;
revoke all on function public.for_you_build(int) from public, anon, authenticated;
