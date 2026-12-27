-- Baget's own house account (test hunts) hunts every 12 hours per scout instead of every 6, like the demo account:
-- about 6 hunts a day, not 12.
update public.profiles
   set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('sweepMinutes', 720)
 where id = '0a99e1e0-5eed-4d3e-8a00-00000000d3e0';
