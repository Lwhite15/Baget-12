-- Scouts were "learning" store bookkeeping and category words: "Likes all fragrances", "Seems like men's and 1.67 oz is
-- your thing lately". Those never reach a product's details now, and what was already learned that way is cleared.
create or replace function public.not_a_taste(t text) returns boolean
language sql immutable parallel safe set search_path = public, pg_temp as $$
  select btrim(coalesce(t, '')) ~* '^(#.*|all .*|final ?sale|(sealed|original|new sealed) box|[0-9]+([.][0-9]+)? ?(fl ?)?(oz|ml))$'
$$;
create or replace function public.clean_traits(x text[]) returns text[]
language sql immutable parallel safe as $$
  select coalesce(array_agg(t order by o), '{}') from (
    select distinct on (lower(btrim(t))) btrim(t) as t, o from unnest(x) with ordinality u(t, o)
     where public.real_trait(t) and not public.not_a_taste(t) order by lower(btrim(t)), o) z
$$;

-- True of a whole category, so not a taste either (kept on products, where men's/women's still matters).
create or replace function public.category_word(t text) returns boolean
language sql immutable parallel safe set search_path = public, pg_temp as $$
  select lower(btrim(coalesce(t, ''))) = any(array['perfume','perfumes','perfume & cologne','cologne','colognes','parfum','fragrance','fragrances','eau de parfum',
    'eau de toilette','edp','edt','men','mens','men''s','women','womens','women''s','unisex','adult','footwear','shoe','shoes','sneaker','sneakers','low top sneaker',
    'low top sneakers','high top sneakers','clothing','clothes','apparel','accessories','watch','watches','primary','inventory','lifestyle','top rated','new release'])
$$;
-- Only words a scout picked up by itself (they're in "learned"); anything the person wrote stays.
update public.agents a set
  traits = (select coalesce(array_agg(t order by o), '{}') from unnest(a.traits) with ordinality u(t, o)
             where not (a.learned ? lower(t) and (public.not_a_taste(t) or public.category_word(t)))),
  learned = (select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from jsonb_each(a.learned) e(k, v)
              where not (public.not_a_taste(k) or public.category_word(k)))
 where exists (select 1 from jsonb_object_keys(a.learned) k where public.not_a_taste(k) or public.category_word(k));
