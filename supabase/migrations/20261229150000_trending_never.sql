-- Trending in your world also leaves out what someone has ruled out in their own words ("no Jordans").
do $$
declare
  def text := pg_get_functiondef('public.trending(int, text)'::regprocedure);
  a1 constant text := $o$       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '), dept, l.category)
  ),
  grp as ($o$;
begin
  if position(a1 in def) = 0 then raise exception 'trending is not the version this expects'; end if;
  execute replace(def, a1, $n$       and not public.wrong_dept(l.title || ' ' || array_to_string(l.traits, ' '), dept, l.category)
       and not exists (select 1 from nevers n where (l.category = n.c or l.category <> all (n.others)) and (l.title || ' ' || coalesce(l.brand, '')) ~* n.re)
  ),
  grp as ($n$);
  def := pg_get_functiondef('public.trending(int, text)'::regprocedure);
  if position('  recent as materialized (' in def) = 0 then raise exception 'trending has no recent step'; end if;
  execute replace(def, '  recent as materialized (', '  nevers as materialized (select * from public.nevers_for(uid)),
  recent as materialized (');
end $$;
