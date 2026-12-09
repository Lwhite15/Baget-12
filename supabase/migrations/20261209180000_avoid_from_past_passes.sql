-- Scouts start with what people already told them: the details in past "Not this product" passes count, minus the same
-- details in things they liked or bought (same rules as learn_from_reaction: never a detail the scout was asked for or
-- has gone for, at most 3).
with r as (
  select f.agent_id, d, case when f.status = 'passed' then 1 else -1 end as step
    from public.finds f join public.listings l on l.id = f.listing_id
   cross join lateral unnest(public.style_details(l.title, l.traits)) d
   where f.agent_id is not null
     and ((f.status = 'passed' and coalesce(f.pass_reason, '') ~* '(product|style)') or f.status in ('liked', 'acquired'))
),
t as (
  select r.agent_id, r.d, least(3, sum(r.step))::int as n
    from r join public.agents a on a.id = r.agent_id
   where coalesce((a.learned ->> r.d)::int, 0) <= 0
     and not exists (select 1 from unnest(a.keywords || a.traits) k where lower(k) like '%' || r.d || '%')
   group by r.agent_id, r.d
  having sum(r.step) > 0
)
update public.agents a set avoid = x.av
  from (select agent_id, jsonb_object_agg(d, n) as av from t group by agent_id) x
 where a.id = x.agent_id and a.avoid = '{}'::jsonb;
