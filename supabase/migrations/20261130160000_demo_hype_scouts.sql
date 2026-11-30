-- The demo account (@maya, screenshots@example.com) used for the daily Reels: room for more scouts (comp plan, 12) and
-- three new scouts (only where the demo account exists, so not in the test database) in hype categories beyond fragrance: streetwear, trading cards, bags. They start hunting on the next sweep.
update public.profiles set plan = 'comp' where id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7';

insert into public.agents (user_id, name, mission_category, keywords, traits, makers, creators, size, mode, voice, learned, icon)
select '0a99e1e0-5eed-4d3e-8a00-0000000054a7', s.name, s.cat, s.keywords, s.traits, s.makers, '{}', s.size, 'ask', s.voice, '{}', '{}'
  from (values
    ('Streetwear Plug', 'apparel', array['Supreme box logo hoodie', 'Stüssy hoodie', 'Aimé Leon Dore'],
       array['heavyweight', 'boxy fit', 'earth tones', 'vintage wash'], array['Supreme', 'Stüssy', 'Aimé Leon Dore', 'Kith'], 'L', 'hype'),
    ('Card Vault', 'collectibles', array['Pokémon booster box', 'PSA 10 Charizard', 'One Piece card game'],
       array['sealed', 'graded', 'PSA 10', 'first edition'], array['Pokémon', 'Bandai'], '', 'hype'),
    ('Bag Check', 'accessories', array['Arc''teryx Mantis', 'Porter Yoshida', 'Telfar shopping bag'],
       array['nylon', 'crossbody', 'black', 'tech fabric'], array['Arc''teryx', 'Porter', 'Telfar'], '', 'chill')
  ) as s(name, cat, keywords, traits, makers, size, voice)
 where exists (select 1 from public.profiles p where p.id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7' and p.plan = 'comp')
   and not exists (select 1 from public.agents a where a.user_id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7' and a.name = s.name);
