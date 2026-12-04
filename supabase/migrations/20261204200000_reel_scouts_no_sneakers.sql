-- The Reel account (Maya) is about AI shopping, not sneakers, streetwear or restocks (Larry, Dec 4 2026). Sneaker Scout
-- and Streetwear Plug go, with their finds and texts, and a furniture scout takes a slot: it hunts rare and vintage
-- tables and other one-of-a-kind pieces for the "my scout found the table I didn't know I needed" Reel. Studio Fit
-- stops hunting restocks.
do $$
declare
  maya constant uuid := '0a99e1e0-5eed-4d3e-8a00-0000000054a7';
  retired constant text[] := array['Sneaker Scout', 'Streetwear Plug'];
begin
  if not exists (select 1 from public.profiles where id = maya) then return; end if;

  delete from public.notes where user_id = maya and agent_id in (select id from public.agents where user_id = maya and name = any (retired));
  delete from public.finds where user_id = maya and agent_id in (select id from public.agents where user_id = maya and name = any (retired));
  delete from public.agents where user_id = maya and name = any (retired);

  update public.agents set traits = array['in stock', 'new colors', 'neutral tones'] where user_id = maya and name = 'Studio Fit';

  insert into public.agents (user_id, name, mission_category, keywords, traits, makers, creators, voice, mode, size)
  select maya, 'Furniture Scout', 'furniture',
         array['vintage mid-century coffee table', 'Danish teak dining table', 'Noguchi coffee table', 'Saarinen tulip side table',
               'rare walnut side table', 'travertine coffee table'],
         array['mid-century', 'walnut', 'teak', 'travertine', 'vintage', 'one of a kind'],
         array['Herman Miller', 'Knoll', 'Vitra'], array['Isamu Noguchi', 'Eero Saarinen', 'George Nakashima', 'Hans Wegner'],
         'chill', 'ask', ''
   where not exists (select 1 from public.agents a where a.user_id = maya and a.name = 'Furniture Scout');
end $$;
