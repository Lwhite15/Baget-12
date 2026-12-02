-- The Reel account (Maya) is rebuilt around what's popular right now, not niche taste (Larry, Dec 2026): Pokémon,
-- sports cards, consoles, the season's tech, jerseys, activewear, toys and hype streetwear. The niche scouts
-- (mid-century furniture, air-cooled Porsches, film cameras, vinyl, desk tech, outdoor gear) go, with their finds and
-- texts; Sneaker Scout and Scent Hunter stay for the app's own demos but are no longer spotlighted in Reels.
do $$
declare
  maya constant uuid := '0a99e1e0-5eed-4d3e-8a00-0000000054a7';
  retired constant text[] := array['Mid-Century Hunter', 'Air-Cooled Garage', 'Darkroom', 'Crate Digger', 'Desk Setup', 'Trail Kit'];
begin
  if not exists (select 1 from public.profiles where id = maya) then return; end if;

  delete from public.notes where user_id = maya and agent_id in (select id from public.agents where user_id = maya and name = any (retired));
  delete from public.finds where user_id = maya and agent_id in (select id from public.agents where user_id = maya and name = any (retired));
  delete from public.agents where user_id = maya and name = any (retired);

  update public.agents set keywords = array['Pokémon 30th Celebration Elite Trainer Box', 'Ascended Heroes Elite Trainer Box',
                                            'Pokémon Mega Evolution booster bundle', 'Pokémon booster display box'],
                           traits = array['sealed', 'retail price', 'in stock', 'English'], makers = array['Pokémon']
   where user_id = maya and name = 'Card Vault';
  update public.agents set keywords = array['Supreme x MM6 Box Logo hoodie', 'Carhartt WIP jacket', 'Fear of God Essentials hoodie', 'Stüssy hoodie'],
                           traits = array['heavyweight', 'boxy fit', 'retail price'], makers = array['Supreme', 'Carhartt WIP', 'Fear of God', 'Stüssy']
   where user_id = maya and name = 'Streetwear Plug';
  update public.agents set keywords = array['Seiko 5 Sports', 'Casio G-Shock', 'Citizen Promaster', 'Rolex Datejust'],
                           traits = array['automatic', 'steel', 'under retail'], makers = array['Seiko', 'Casio', 'Citizen', 'Rolex']
   where user_id = maya and name = 'Watch Desk';

  insert into public.agents (user_id, name, mission_custom, keywords, traits, makers, voice)
  select maya, s.name, s.mission, s.keywords, s.traits, s.makers, s.voice
    from (values
      ('Rookie Room', 'sports cards: hot rookies, hobby boxes and graded cards',
         array['Cooper Flagg Topps Chrome rookie', 'Topps Chrome Basketball hobby box', 'Panini Prizm Football', 'Topps Chrome Baseball'],
         array['PSA 10', 'rookie', 'sealed', 'auto'], array['Topps', 'Panini', 'Bowman'], 'hype'),
      ('Console Watch', 'game consoles and big game releases in stock at retail',
         array['PS5 Pro', 'Nintendo Switch 2 Mario Kart World bundle', 'GTA VI PS5', 'PlayStation Portal'],
         array['in stock', 'retail price', 'bundle', 'new'], array['Sony', 'Nintendo'], 'hype'),
      ('Tech Drop', 'the season''s most-wanted tech and gadgets',
         array['AirPods Pro 3', 'Ray-Ban Meta Gen 3', 'Fujifilm instax Mini', 'Apple AirTag 4 pack'],
         array['in stock', 'deal', 'new'], array['Apple', 'Ray-Ban', 'Meta', 'Fujifilm'], 'straight'),
      ('Kit Room', 'soccer and sports jerseys, current and retro',
         array['Messi Inter Miami jersey', 'FC Barcelona Ronaldinho 2005 jersey', 'Mexico World Cup jersey', 'Argentina World Cup jersey'],
         array['authentic', 'retro', 'player version'], array['adidas', 'Nike'], 'hype'),
      ('Studio Fit', 'activewear people actually want: Alo, Lululemon, Gymshark',
         array['Alo Yoga sweatpants', 'Lululemon Define jacket', 'Gymshark leggings', 'Alo Yoga hoodie'],
         array['in stock', 'restock', 'new colors'], array['Alo Yoga', 'Lululemon', 'Gymshark'], 'chill'),
      ('Toy Run', 'the year''s hard-to-get toys and collectibles',
         array['NeeDoh Nice Ice Baby', 'LEGO Speed Champions', 'Jellycat plush', 'Squishmallows Pokémon Pikachu'],
         array['in stock', 'retail price', 'gift'], array['Schylling', 'LEGO', 'Jellycat', 'Squishmallows'], 'chill')
    ) as s(name, mission, keywords, traits, makers, voice)
   where not exists (select 1 from public.agents a where a.user_id = maya and a.name = s.name);
end $$;
