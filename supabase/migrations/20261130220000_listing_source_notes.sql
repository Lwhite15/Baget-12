-- Store names sometimes arrive with a research note attached: "fragrancelord.com (guide, no price seen)",
-- "aromatick.com (review, price approx $250-300 for 100ml)". The note showed in the apps (and on Buy buttons), and
-- review and guide pages aren't stores. Every listing write now cleans the name, and pages that are only a review,
-- guide, blog, article or forum are tagged 'intel' (kept for scouts' knowledge, left out of Trending and buying).
create or replace function public.clean_listing_source() returns trigger
language plpgsql as $$
declare
  note text := substring(new.source from '\(([^()]*)\)\s*$');
begin
  if note is not null and note ~* '(review|guide|blog|article|forum|price|seen)' then
    if note ~* '^\s*(review|guide|blog|article|forum)' then
      new.tags := array(select distinct unnest(coalesce(new.tags, '{}'::text[]) || array['intel']));
    end if;
    new.source := btrim(regexp_replace(new.source, '\s*\([^()]*\)\s*$', ''));
  end if;
  return new;
end $$;

drop trigger if exists listings_clean_source on public.listings;
create trigger listings_clean_source before insert or update of source on public.listings
  for each row execute function public.clean_listing_source();

-- The ones already saved.
update public.listings set source = source
 where source ~ '\([^()]*\)\s*$' and substring(source from '\(([^()]*)\)\s*$') ~* '(review|guide|blog|article|forum|price|seen)';
