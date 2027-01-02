-- Two early testers' complimentary Pro ended Jan 1, 2027. Larry gave both three more years (to Jan 1, 2030, midnight ET).
-- Never shortens a longer plan, and leaves comped accounts alone.
update public.profiles
   set plan = 'pro', pro_until = '2030-01-01 05:00:00+00'
 where handle in ('baget57548', 'baget96824')
   and plan <> 'comp'
   and coalesce(pro_until, '-infinity') < '2030-01-01 05:00:00+00';
