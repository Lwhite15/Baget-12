-- The house account (Baget's own catalog and the source for the screenshot account) was recreated today under
-- house@example.com. It's Baget's, not a customer, and needs its 3 scouts: complimentary Pro.
update public.profiles set plan = 'comp', display_name = 'Baget'
 where id = '0a99e1e0-5eed-4d3e-8a00-00000000d3e0';
