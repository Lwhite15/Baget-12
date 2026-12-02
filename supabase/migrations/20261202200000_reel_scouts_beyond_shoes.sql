-- The Reel account (Maya, screenshots@example.com) gets four more scouts outside shoes and cologne, so the daily Reels
-- can spotlight a different world each day (Larry, Dec 2026). Added only if the account exists and doesn't have them;
-- the regular sweep fills them with finds. With its 8 scouts that makes 12, the squad limit.
insert into public.agents (user_id, name, mission_custom, keywords, traits, makers, voice)
select '0a99e1e0-5eed-4d3e-8a00-0000000054a7'::uuid, s.name, s.mission, s.keywords, s.traits, s.makers, s.voice
  from (values
    ('Darkroom', 'vintage film cameras and lenses',
       array['Contax T2', 'Olympus Stylus Epic', 'Leica M6', 'Yashica T4', 'Canon AE-1'],
       array['tested', 'working flash', '35mm', 'point and shoot', 'clean glass'], array['Contax', 'Olympus', 'Leica', 'Yashica'], 'chill'),
    ('Crate Digger', 'original vinyl pressings and records',
       array['first pressing vinyl', 'A Tribe Called Quest vinyl', 'Blue Note original pressing', 'Japanese pressing vinyl'],
       array['original pressing', 'VG+', 'near mint', 'OBI strip'], array['Blue Note', 'Jive', 'Def Jam'], 'hype'),
    ('Desk Setup', 'design-forward tech, keyboards and audio gear',
       array['Teenage Engineering', 'mechanical keyboard aluminum', 'Bang & Olufsen speaker', 'vintage hi-fi receiver'],
       array['aluminum', 'wireless', 'limited edition', 'minimal'], array['Teenage Engineering', 'Bang & Olufsen', 'Keychron'], 'straight'),
    ('Trail Kit', 'outdoor and camping gear',
       array['Arc''teryx Beta jacket', 'Snow Peak titanium', 'ultralight tent', 'Patagonia Retro-X'],
       array['Gore-Tex', 'ultralight', 'titanium', 'packable'], array['Arc''teryx', 'Snow Peak', 'Patagonia', 'Big Agnes'], 'chill')
  ) as s(name, mission, keywords, traits, makers, voice)
 where exists (select 1 from public.profiles p where p.id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7'::uuid)
   and not exists (select 1 from public.agents a where a.user_id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7'::uuid and a.name = s.name)
   and (select count(*) from public.agents a where a.user_id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7'::uuid) <= 8;
