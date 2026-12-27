-- The demo account (@maya, filmed for the Reels) hunts every 12 hours per scout instead of every 6: about 10 hunts a day,
-- not 20. It was a fifth of all hunts, each one a paid Claude + Gemini search.
update public.profiles
   set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('sweepMinutes', 720)
 where id = '0a99e1e0-5eed-4d3e-8a00-0000000054a7';
