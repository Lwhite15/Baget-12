-- Passing on one thing taught a scout "not into" every detail it had, even the ones the person asked for (a "woody and
-- smoky" scout that's "not into smoky"). Those went to the hunt too. What someone asked for wins:
--   * never "not into" a style or brand that's on the scout's own list;
--   * one pass (-1) never counts against a word in what they typed. Repeated passes, "Not into <brand>" and telling the
--     scout in chat (-2, -3) still do.
create or replace function public.asked_words(a public.agents) returns text
language sql immutable parallel safe set search_path = public, pg_temp as $$
  select ' ' || regexp_replace(lower(concat_ws(' ', a.mission_custom, array_to_string(a.keywords, ' '), array_to_string(a.traits, ' '),
                 array_to_string(a.makers, ' '), array_to_string(a.loves, ' '))), '[^[:alnum:]]+', ' ', 'g') || ' '
$$;
create or replace function public.asked_wins() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare said text;
begin
  if new.learned is null or jsonb_typeof(new.learned) <> 'object' or new.learned::text !~ ': -' then return new; end if;
  said := public.asked_words(new);
  new.learned := (
    select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(new.learned) e
     where not (jsonb_typeof(e.value) = 'number' and (e.value #>> '{}')::numeric < 0 and (
       exists (select 1 from unnest(coalesce(new.traits, '{}') || coalesce(new.makers, '{}')) x where lower(btrim(x)) = lower(btrim(e.key)))
       or ((e.value #>> '{}')::numeric > -2
           and position(' ' || btrim(regexp_replace(lower(e.key), '[^[:alnum:]]+', ' ', 'g')) || ' ' in said) > 0))));
  return new;
end $$;
revoke all on function public.asked_words(public.agents), public.asked_wins() from public, anon, authenticated;
drop trigger if exists agents_asked_wins on public.agents;
create trigger agents_asked_wins before insert or update on public.agents for each row execute function public.asked_wins();
-- Scouts that already picked up a contradiction (updated_at moves, nothing else).
update public.agents set learned = learned where learned::text ~ ': -';
