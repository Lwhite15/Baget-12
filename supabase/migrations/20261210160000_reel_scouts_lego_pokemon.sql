-- The Reel account (Maya) gets two collector scouts so the daily Reels can show something besides watches and
-- fragrance (Larry, Dec 10 2026: "look up rare Legos, Pokémon cards"). Brick Vault hunts rare and retired LEGO sets,
-- Card Vault hunts Pokémon cards and sealed boxes. Maya's Pro squad holds 5 scouts and has 3, so both fit. Only where
-- the account exists (not in the test database).
do $$
declare
  maya constant uuid := '0a99e1e0-5eed-4d3e-8a00-0000000054a7';
begin
  if not exists (select 1 from public.profiles where id = maya) then return; end if;

  insert into public.agents (user_id, name, mission_custom, keywords, traits, makers, voice, mode)
  select maya, s.name, s.mission, s.keywords, s.traits, s.makers, s.voice, 'ask'
    from (values
      ('Brick Vault', 'rare and retired LEGO sets worth building or displaying',
         array['retired LEGO Star Wars UCS set', 'LEGO Icons', 'LEGO Ideas', 'rare LEGO set', 'LEGO Technic flagship'],
         array['retired', 'sealed', 'display set', 'complete'], array['LEGO'], 'straight'),
      ('Card Vault', 'Pokémon cards: chase cards, graded slabs and sealed boxes',
         array['Charizard card', 'Pokémon Elite Trainer Box', 'Pokémon booster bundle', 'Pokémon illustration rare', 'PSA 10 Pokémon card'],
         array['English', 'sealed', 'graded', 'near mint'], array['Pokémon'], 'straight')
    ) as s(name, mission, keywords, traits, makers, voice)
   where not exists (select 1 from public.agents a where a.user_id = maya and a.name = s.name)
     and (select count(*) from public.agents a where a.user_id = maya) < public.scout_limit(maya);
end $$;
