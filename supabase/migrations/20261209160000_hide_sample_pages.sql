-- Sample and decant pages: a decant shop's "…-sample-decants" page was listed with its full-bottle price ($230), but the
-- page opens on the sample sizes. Those pages aren't the product itself (the same rule scouts already use for "sample"
-- in a title), so new ones are no longer listed. Here, for the ones already in:
--  * open finds on them are dropped (deleted, not marked "removed", so they don't count as a pass on that perfume),
--  * they leave the store catalog For You draws from,
--  * pages nobody has saved, shared or reacted to are deleted. Liked and bought ones stay in people's history.
create temporary table sample_pages as
  select l.id from public.listings l
   where l.category = 'fragrance'
     and l.url ~* '/products/([^/?#]*-)?(samples?|decants?|sampler)(-[^/?#]*)?([/?#]|$)';

delete from public.finds f using sample_pages s where f.listing_id = s.id and f.status = 'open';

update public.listings l set tags = array_remove(l.tags, 'catalog') from sample_pages s where l.id = s.id and 'catalog' = any(l.tags);

delete from public.listings l using sample_pages s
 where l.id = s.id
   and not exists (select 1 from public.finds f where f.listing_id = l.id)
   and not exists (select 1 from public.feed_reactions r where r.listing_id = l.id)
   and not exists (select 1 from public.shares x where x.listing_id = l.id)
   and not exists (select 1 from public.suggestions g where g.listing_id = l.id)
   and not exists (select 1 from public.release_reminders m where m.listing_id = l.id)
   and not exists (select 1 from public.purchases p where p.listing_id = l.id);
drop table sample_pages;
