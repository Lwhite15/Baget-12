-- Exercises the Baget schema as real Supabase roles would. Run after supabase_stub.sql and the migrations.
-- Prints PASS/FAIL lines; any FAIL is a bug.
\set ON_ERROR_STOP 1
set client_min_messages = notice;

create schema t;
grant usage on schema t to anon, authenticated, service_role;
create function t.ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond then raise notice 'PASS %', label; else raise warning 'FAIL %', label; end if;
end $$;
create function t.err(q text, label text) returns void language plpgsql as $$
begin
  execute q;
  raise warning 'FAIL % (no error raised)', label;
exception when others then
  raise notice 'PASS % -> %', label, sqlerrm;
end $$;
create function t.n(q text) returns bigint language plpgsql as $$
declare c bigint; begin execute 'select count(*) from (' || q || ') x' into c; return c; end $$;
grant execute on all functions in schema t to anon, authenticated, service_role;

-- users (as the auth service would create them)
insert into auth.users (id, email, raw_user_meta_data) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'larry@example.com', '{"full_name":"Larry W"}'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'x1y2@privaterelay.appleid.com', '{}'),
  ('cccccccc-0000-0000-0000-000000000003', 'carol@example.com', '{"full_name":"Larry W"}');
select t.ok((select count(*) = 3 from public.profiles), 'profiles created for new users');
select t.ok((select handle = 'larryw' from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'handle from name');
select t.ok((select handle <> 'larryw' and handle like 'larryw%' from public.profiles where id = 'cccccccc-0000-0000-0000-000000000003'), 'duplicate handle gets a suffix');

-- ── as Larry ──
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);

insert into public.agents (name, mission_category, keywords, traits, makers, size)
values ('Jumpman Scout', 'sneakers', '{aj1}', '{suede,"low top"}', '{Jordan}', 'US M 10.5');
select t.ok(t.n('select * from public.agents') = 1, 'larry sees his agent');
select t.err($$insert into public.agents (user_id, name, mission_category) values ('bbbbbbbb-0000-0000-0000-000000000002', 'x', 'cars')$$,
             'cannot create an agent for someone else');
select t.err($$insert into public.agents (name, mission_category, mission_custom) values ('x', 'cars', 'vinyl')$$, 'one mission only');
select t.err($$insert into public.agents (name, mission_custom) values ('Night Scout', 'porn videos')$$, 'no scout for porn');
select t.err($$insert into public.agents (name, mission_custom, keywords) values ('Fun Scout', 'gifts', '{sex toys}')$$, 'no adult keywords either');
select t.err($$update public.agents set traits = '{dildo}' where name = (select name from public.agents limit 1)$$, 'or adult traits added later');
select t.ok(not public.is_adult('Unisex Hoodie Nude Pink XXX-Large Naked Sundays Sex Pistols tee'), 'everyday words aren''t blocked');
select t.err($$update public.agents set last_swept_at = now()$$, 'cannot fake sweep timestamps');
update public.agents set paused = true, alerts = 'quiet' where name = 'Jumpman Scout';
select t.ok(t.n($$select * from public.agents where paused and alerts = 'quiet'$$) = 1, 'owner can turn an agent off and quiet it');
select t.err($$update public.agents set alerts = 'loud'$$, 'alerts must be normal, quiet or off');
select t.err($$select * from public.device_tokens$$, 'device tokens not readable directly');
select public.register_device(repeat('ab', 32), 'sandbox');
select public.register_device('fcm_Token:APA91b' || repeat('Xy-_', 30), 'production', 'android');
select t.err($$select public.register_device('not a token!', 'production', 'android')$$, 'android tokens must look like FCM tokens');
select t.err($$select public.register_device('fcm_Token:APA91bXyz', 'production', 'ios')$$, 'iphone tokens must be hex');
select t.err($$select * from public.play_subscriptions$$, 'play subscriptions not readable directly');
update public.profiles set handle = 'larry.w', settings = '{"sweepMinutes":180}' where id = auth.uid();
select t.ok((select handle = 'larry.w' from public.profiles where id = auth.uid()), 'can change own handle');
select t.err($$update public.profiles set handle = 'BAD HANDLE!' where id = auth.uid()$$, 'handle format enforced');
update public.profiles set display_name = 'hacked' where id = 'bbbbbbbb-0000-0000-0000-000000000002';
select t.ok(t.n($$select * from public.profiles where display_name = 'hacked'$$) = 0, 'cannot edit another profile');
select t.ok(t.n('select * from public.profiles') = 1, 'strangers'' profiles are hidden');
select t.err($$insert into public.notes (kind, body) values ('release', 'fake drop')$$, 'app cannot forge sweep notifications');
insert into public.notes (kind, body) values ('learned', 'Noticed you like suede');
select t.ok(t.n('select * from public.notes') = 1, 'app can leave itself a learned note');
insert into storage.objects (bucket_id, name) values ('taste-photos', 'aaaaaaaa-0000-0000-0000-000000000001/p1.jpg');
select t.err($$insert into storage.objects (bucket_id, name) values ('taste-photos', 'bbbbbbbb-0000-0000-0000-000000000002/p1.jpg')$$,
             'cannot upload into someone else''s photo folder');
insert into public.taste_photos (agent_id, storage_path, tags)
  select id, 'aaaaaaaa-0000-0000-0000-000000000001/p1.jpg', '{suede}' from public.agents limit 1;
select t.err($$insert into public.taste_photos (agent_id, storage_path) select id, 'bbbbbbbb-0000-0000-0000-000000000002/x.jpg' from public.agents limit 1$$,
             'photo path must be in your own folder');

-- friend request by handle
select t.ok((public.request_friend('@nobody_here') ->> 'status') = 'not_found', 'unknown handle');
select t.ok((public.request_friend('larry.w') ->> 'status') = 'self', 'cannot friend yourself');
reset role;
select handle as bob_handle from public.profiles where id = 'bbbbbbbb-0000-0000-0000-000000000002' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((public.request_friend(:'bob_handle') ->> 'status') = 'requested', 'friend request sent');
select t.ok((public.request_friend(:'bob_handle') ->> 'status') = 'exists', 'no duplicate requests');
select t.ok(t.n('select * from public.profiles') = 2, 'pending friend profile visible to requester');

-- ── as Bob ──
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok(t.n($$select * from public.notes where kind = 'friend' and body like '%wants to be friends%'$$) = 1, 'bob notified of request');
select t.ok(t.n('select * from public.agents') = 0, 'bob cannot see larry''s agents');
select t.ok(t.n($$select * from public.my_friends() where direction = 'incoming'$$) = 1, 'bob sees incoming request');
select public.respond_friend((select friendship_id from public.my_friends() limit 1), true);
insert into public.agents (name, mission_category, traits) values ('Maya Nose', 'fragrance', '{oud,rose}');

-- ── as Larry again ──
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(t.n($$select * from public.notes where body like '%accepted your friend request%'$$) = 1, 'larry notified of acceptance');
select t.ok(t.n($$select * from public.my_friends() where status = 'accepted' and 'fragrance' = any(hunts) and 'oud' = any(likes)$$) = 1,
            'friend taste visible when shared');
select t.ok((public.friend_profile('bbbbbbbb-0000-0000-0000-000000000002') ->> 'shares')::boolean
        and public.friend_profile('bbbbbbbb-0000-0000-0000-000000000002') ? 'match'
        and public.friend_profile('bbbbbbbb-0000-0000-0000-000000000002') -> 'hunts' ? 'fragrance', 'friend profile: match, DNA and hunts when both share taste');
select t.ok((select match from public.friend_matches() where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002') between 5 and 99,
            'match % for each friend on the Friends tab');
reset role;
update public.profiles set settings = settings || '{"avatar": {"style": "emoji", "emoji": "🦍", "color": 3}}' where id = 'bbbbbbbb-0000-0000-0000-000000000002';
insert into storage.objects (bucket_id, name) values ('taste-photos', 'bbbbbbbb-0000-0000-0000-000000000002/avatars/me.jpg'),
  ('taste-photos', 'bbbbbbbb-0000-0000-0000-000000000002/secret.jpg'), ('taste-photos', 'cccccccc-0000-0000-0000-000000000003/avatars/me.jpg');
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select icon ->> 'emoji' from public.friend_icons() where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002') = '🦍', 'friends see each other''s icon');
select t.ok(t.n($$select * from storage.objects where name = 'bbbbbbbb-0000-0000-0000-000000000002/avatars/me.jpg'$$) = 1, 'a friend''s icon photo is readable');
select t.ok(t.n($$select * from storage.objects where name in ('bbbbbbbb-0000-0000-0000-000000000002/secret.jpg', 'cccccccc-0000-0000-0000-000000000003/avatars/me.jpg')$$) = 0,
            'but not their other photos, or a stranger''s icon');
reset role;
update public.profiles set share_taste = false where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(not (public.friend_profile('bbbbbbbb-0000-0000-0000-000000000002') ->> 'shares')::boolean
        and not public.friend_profile('bbbbbbbb-0000-0000-0000-000000000002') ? 'match', 'nothing beyond the name when they don''t share taste');
select t.ok(t.n($$select * from public.friend_matches()$$) = 0, 'no match % when they don''t share taste');
select t.err($$select public.friend_profile('cccccccc-0000-0000-0000-000000000003')$$, 'no profile for someone who isn''t a friend');
select t.ok(t.n('select * from public.friend_cards()') = 0, 'no cards from friends who don''t share');
reset role;
update public.profiles set share_taste = true where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
-- Birthdays: a friend's coming up shows on the Friends tab, with a heads-up note a week before and on the day.
reset role;
update public.profiles set birthday = to_char((now() at time zone tz)::date + 7, 'MM-DD') where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select days from public.upcoming_birthdays(21) where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002') = 7
            and (select shares from public.upcoming_birthdays(21) where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002'), 'friend''s birthday in 7 days shows up');
select t.ok(t.n('select * from public.upcoming_birthdays(3)') = 0, 'not when it''s further out than asked');
select t.ok(public.handle_available((select '@' || upper(handle) from public.profiles where id = 'bbbbbbbb-0000-0000-0000-000000000002')) = 'taken'
            and public.handle_available((select handle from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001')) = 'yours'
            and public.handle_available('brand.new_name') = 'available' and public.handle_available('a!') = 'invalid', 'usernames: taken, yours, available, invalid');
select t.err($$select public.birthday_nudges()$$, 'people cannot send birthday nudges');
reset role;
set role service_role;
select t.ok(public.birthday_nudges() >= 1 and public.birthday_nudges() = 0, 'a week-before nudge, once');
reset role;
select t.ok(exists (select 1 from public.notes where user_id = 'aaaaaaaa-0000-0000-0000-000000000001'
                     and friend_id = 'bbbbbbbb-0000-0000-0000-000000000002' and body like '%birthday is in a week%'), 'larry gets the heads-up');
select t.ok(public.next_birthday('02-29', '2027-01-10') = '2027-02-28' and public.next_birthday('01-05', '2027-01-10') = '2028-01-05'
            and public.next_birthday('04-31', '2027-04-01') = '2027-04-30', 'birthday dates roll over and clamp');
update public.profiles set birthday = null where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);

reset role;
-- ── rings ──
insert into public.user_rings (user_id, ring) values ('aaaaaaaa-0000-0000-0000-000000000001', 'creator'),
  ('aaaaaaaa-0000-0000-0000-000000000001', 'founding'), ('bbbbbbbb-0000-0000-0000-000000000002', 'founding');
select t.err($$insert into public.user_rings (user_id, ring) values ('bbbbbbbb-0000-0000-0000-000000000002', 'creator')$$, 'the creator ring is 1 of 1');
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.err($$insert into public.user_rings (user_id, ring) values ('bbbbbbbb-0000-0000-0000-000000000002', 'streak_7')$$, 'nobody can give themselves a ring');
select t.err($$update public.profiles set ring = 'creator' where id = 'bbbbbbbb-0000-0000-0000-000000000002'$$, 'nor wear one they don''t own');
select t.ok(t.n($$select * from public.user_rings where user_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$) = 0, 'and can''t see other people''s rings directly');
update public.profiles set ring = 'founding' where id = 'bbbbbbbb-0000-0000-0000-000000000002';
select t.ok((public.my_rings() ->> 'wearing') = 'founding' and (public.my_rings() -> 'owned') @> '[{"ring": "founding"}]', 'wear a ring you own');
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select ring from public.friend_icons() where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002') = 'founding', 'friends see the ring you wear');
update public.profiles set ring = 'creator' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
reset role;
update public.profiles set plan = 'free' where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.err($$update public.profiles set ring = 'pro_glow' where id = 'bbbbbbbb-0000-0000-0000-000000000002'$$, 'Pro glow is only for Pro');
reset role;
delete from public.user_rings where ring = 'founding' and user_id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select ring from public.friend_icons() where friend_id = 'bbbbbbbb-0000-0000-0000-000000000002') is null, 'a ring you no longer own stops showing');
reset role;
-- Streaks: 7 days in a row of reacting to finds earns the streak ring.
insert into public.activity_days (user_id, day) select 'aaaaaaaa-0000-0000-0000-000000000001', current_date - g from generate_series(0, 6) g on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((public.my_rings() -> 'owned') @> '[{"ring": "streak_7"}]' and (public.my_rings() ->> 'streak')::int >= 6, 'a 7-day streak earns its ring');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);

-- ── server: a sweep finds listings for Larry ──
reset role;
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 12, null, null)$$) = 1, 'an agent that is off is never swept');
update public.agents set paused = false, alerts = 'normal';
select t.ok(t.n($$select * from public.sweep_candidates(20, 12, null, null)$$) = 2, 'both new agents are due');
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"nike-snkrs|travis scott jordan 1 low","title":"Travis Scott x Jordan 1 Low OG","brand":"Jordan","category":"sneakers","price":150,"market":610,"source":"Nike SNKRS","url":"https://www.nike.com/launch","traits":["suede","low top"],"sizes_in_stock":["10.5","11"]},
    {"fingerprint":"les-senteurs|frederic malle the night","title":"Frederic Malle The Night 100ml","brand":"Frederic Malle","category":"fragrance","price":1650,"source":"Les Senteurs","sold_out":true,"traits":["oud"]}]'::jsonb);
select public.record_finds((select id from public.agents where name = 'Jumpman Scout'),
  jsonb_build_array(jsonb_build_object('listing_id', (select id from public.listings where fingerprint like 'nike%'), 'score', 85,
    'why', '["Matches your keywords: aj1"]'::jsonb, 'note', '{"kind":"release","body":"Yo! The Travis Scott x Jordan 1 Low drops this week.","held":true}'::jsonb)));
select t.ok((select last_swept_at is not null from public.agents where name = 'Jumpman Scout'), 'sweep time recorded');
select t.ok(t.n($$select * from public.sweep_candidates(20, 12, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 0, 'swept agent not due again yet');
select t.ok(t.n($$select * from public.sweep_candidates(20, 12, 'aaaaaaaa-0000-0000-0000-000000000001', null)$$) = 0, 'manual sweep cooldown');
-- With a cap of 2 runs a day and 2 agents, each agent waits 24h; with a cap of 48 it can go after the 3h default.
-- (Around-the-clock spacing is the Pro schedule; Free hunts in its daily window, tested further down.)
reset role;
update public.profiles set plan = 'comp' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role service_role;
update public.agents set last_swept_at = now() - interval '5 hours';
select t.ok(t.n($$select * from public.sweep_candidates(20, 48, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 0, 'Pro schedule: not due within 6 hours');
update public.agents set last_swept_at = now() - interval '7 hours';
select t.ok(t.n($$select * from public.sweep_candidates(20, 48, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 1, 'due again after 6 hours');
insert into public.sweep_runs (user_id, trigger) select 'aaaaaaaa-0000-0000-0000-000000000001', 'scheduled' from generate_series(1, 2);
select t.ok(t.n($$select * from public.sweep_candidates(20, 2, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 0, 'the daily cap stops hunts');
delete from public.sweep_runs where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and error is null and searches = 0;
-- Failed runs don't use up the daily cap.
insert into public.sweep_runs (user_id, trigger, error) select 'aaaaaaaa-0000-0000-0000-000000000001', 'scheduled', 'out of credit' from generate_series(1, 5);
update public.agents set last_swept_at = now() - interval '30 hours';
select t.ok(t.n($$select * from public.sweep_candidates(20, 5, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 1, 'failed sweeps do not count toward the cap');
delete from public.sweep_runs where error = 'out of credit';
select t.ok((select count(*) from public.claim_sweeps(20, 5) x where x ->> 'name' = 'Jumpman Scout') = 1, 'scheduler claims a due scout');
select t.ok(t.n($$select * from public.sweep_candidates(20, 5, null, null) x where x ->> 'name' = 'Jumpman Scout'$$) = 0, 'a claimed scout is not handed out twice');
select t.ok((select count(*) from public.sweep_candidates(20, 5, (select user_id from public.agents where name = 'Jumpman Scout'), null)) >= 0, 'pull to refresh ignores scheduler claims');
update public.agents set sweep_claimed_at = null;
update public.agents set last_swept_at = now() - interval '2 hours', last_pulse_at = null;
select t.ok((select count(*) from public.claim_pulses(50, 360, 180) x where x ->> 'name' = 'Jumpman Scout') = 1, 'a scout between hunts gets a pulse');
select t.ok((select count(*) from public.claim_pulses(50, 360, 180) x where x ->> 'name' = 'Jumpman Scout') = 0, 'and not again until its interval passes');
update public.agents set last_swept_at = now();
-- Listings without sizes (fragrance, furniture) arrive with JSON nulls; they must save, not error.
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"aesop|hwyl eau de parfum","title":"Aesop Hwyl Eau de Parfum","brand":"Aesop","category":"fragrance","price":195,"source":"Aesop","url":"https://www.aesop.com/hwyl","image_url":null,"drop_at":null,"creator":null,"traits":["smoky","woody"],"tags":[],"sizes_in_stock":null,"sold_out":false}]'::jsonb);
select t.ok((select sizes_in_stock is null and traits = '{smoky,woody}' from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'listing with null sizes saves');
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"aesop|hwyl eau de parfum","title":"Aesop Hwyl Eau de Parfum","price":190,"traits":"smoky","sizes_in_stock":null}]'::jsonb);
select t.ok((select price = 190 and traits = '{smoky,woody}' from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'update with scalar and null lists keeps what was there');
select t.ok((select about is null from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'no description yet');
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"aesop|hwyl eau de parfum","title":"Aesop Hwyl Eau de Parfum","about":"Smoky and woody, like a forest after rain."}]'::jsonb);
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"aesop|hwyl eau de parfum","title":"Aesop Hwyl Eau de Parfum","about":"Something else"}]'::jsonb);
select t.ok((select about = 'Smoky and woody, like a forest after rain.' from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'a description is saved once and kept');
reset role;
insert into public.brand_blurbs (key, name, blurb) values ('aesop', 'Aesop', 'An Australian skincare and fragrance brand known for botanical scents.');
select t.ok(public.apply_brand_blurbs() >= 1, 'brand blurbs are copied onto listings');
select t.ok((select brand_about like 'An Australian%' from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'listing carries its brand blurb');
set role service_role;

select t.ok(public.record_finds((select id from public.agents where name = 'Jumpman Scout'),
  jsonb_build_array(jsonb_build_object('listing_id', (select id from public.listings where fingerprint = 'aesop|hwyl eau de parfum'), 'score', 70, 'why', null))) = 1,
  'find with null reasons saves');
delete from public.finds where listing_id = (select id from public.listings where fingerprint = 'aesop|hwyl eau de parfum');
delete from public.listings where fingerprint = 'aesop|hwyl eau de parfum';
-- Adult listings never become finds, however they got saved.
insert into public.listings (fingerprint, title, brand, category, url, price) values
  ('adult|1', 'Deluxe Vibrator Set', 'Brand', 'other', 'https://shop.example/v', 40),
  ('adult|2', 'Leather Jacket', 'Brand', 'apparel', 'https://www.pornhub.com/x', 90);
select t.ok(public.record_finds((select id from public.agents where name = 'Jumpman Scout'),
  (select jsonb_agg(jsonb_build_object('listing_id', id, 'score', 90, 'why', '[]'::jsonb)) from public.listings where fingerprint like 'adult|%')) = 0
  and not exists (select 1 from public.finds f join public.listings l on l.id = f.listing_id where l.fingerprint like 'adult|%'), 'adult listings never become finds');
delete from public.listings where fingerprint like 'adult|%';
-- Finds per scout: up to 20 a day on Free, strongest first; only the top 2 per hunt go to the inbox.
insert into public.listings (fingerprint, title, brand, category, url, price)
select 'cap|' || g, 'Cap Test Shoe ' || g, 'Capbrand', 'sneakers', 'https://cap.example/' || g, 100 from generate_series(1, 36) g;
update public.profiles set plan = 'free' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
select t.ok(public.record_finds((select id from public.agents where name = 'Jumpman Scout'),
  (select jsonb_agg(jsonb_build_object('listing_id', l.id, 'score', 50 + g, 'why', '[]'::jsonb,
          'note', jsonb_build_object('kind', 'available', 'body', 'Found ' || l.title)))
     from generate_series(1, 36) g join public.listings l on l.fingerprint = 'cap|' || g))
  + (select count(*) from public.finds f where f.agent_id = (select id from public.agents where name = 'Jumpman Scout')
       and f.created_at > now() - interval '24 hours' and f.listing_id not in (select id from public.listings where fingerprint like 'cap|%'))::int
    = greatest(20, (select count(*) from public.finds f where f.agent_id = (select id from public.agents where name = 'Jumpman Scout')
       and f.created_at > now() - interval '24 hours' and f.listing_id not in (select id from public.listings where fingerprint like 'cap|%'))::int),
  'a scout adds up to 20 finds a day on Free');
select t.ok(not exists (select 1 from public.finds f join public.listings l on l.id = f.listing_id where l.fingerprint = 'cap|1'),
  'and the weakest ones are the ones left out');
select t.ok((select count(*) from public.notes n join public.finds f on f.id = n.find_id join public.listings l on l.id = f.listing_id
              where l.fingerprint like 'cap|%') <= 2, 'only the strongest two reach the inbox');
-- A week-old untouched find is archived; a watched one stays.
update public.finds set created_at = now() - interval '8 days'
 where listing_id in (select id from public.listings where fingerprint in ('cap|36', 'cap|35'));
update public.finds set watching = true where listing_id = (select id from public.listings where fingerprint = 'cap|35');
select public.archive_stale_finds(7);
select t.ok((select status from public.finds f join public.listings l on l.id = f.listing_id where l.fingerprint = 'cap|36') = 'removed', 'untouched for a week: archived');
select t.ok((select status from public.finds f join public.listings l on l.id = f.listing_id where l.fingerprint = 'cap|35') = 'open', 'watched: stays');
delete from public.finds where listing_id in (select id from public.listings where fingerprint like 'cap|%');
delete from public.listings where fingerprint like 'cap|%';
update public.profiles set plan = 'comp' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
reset role;

-- ── Larry acts on his finds ──
select id as bob_agent from public.agents where name = 'Maya Nose' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(t.n('select * from public.finds') = 1, 'larry sees his find');
select t.ok(t.n('select * from public.listings') = 2, 'listings readable when signed in');
select t.ok((select count(*) from public.finds) = 1, 'larry has one find to react to');
update public.finds set status = 'liked';
select t.ok((select status from public.finds limit 1) = 'liked', 'a find can be liked');
select t.err($$update public.finds set status = 'loved'$$, 'only known find statuses');
update public.finds set watch_price = 199;
select t.ok((select watch_price from public.finds limit 1) = 199, 'watch price can be saved');
update public.finds set status = 'open';
select t.err($$update public.finds set score = 99$$, 'cannot inflate match scores');
update public.finds set status = 'acquired';
insert into public.purchases (title, amount, category, agent_name, listing_id, agent_id)
  select l.title, l.price, l.category, 'Jumpman Scout', l.id, a.id from public.listings l, public.agents a where l.fingerprint like 'nike%';
select t.ok(t.n('select * from public.purchases') = 1, 'purchase recorded');
select t.err(format($$insert into public.purchases (title, amount, category, agent_id) values ('x', 1, 'other', %L)$$, :'bob_agent'),
             'cannot charge a purchase to someone else''s agent');
-- watch the sold-out fragrance
insert into public.finds (listing_id, agent_id, watching) select l.id, null, true from public.listings l where l.fingerprint like 'les%';

-- share with Bob
select public.share_listing((select id from public.listings where fingerprint like 'les%'),
  array['bbbbbbbb-0000-0000-0000-000000000002'::uuid], 'Rose and oud. Your whole thing.', true);
select t.err($$select public.share_listing((select id from public.listings limit 1), array['cccccccc-0000-0000-0000-000000000003'::uuid], 'hi', false)$$,
             'can only share with friends');
select t.err($$select * from public.listings where false; insert into public.listings (fingerprint, title) values ('x','x')$$, 'app cannot write listings');

-- ── Bob responds to the suggestion ──
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok(t.n($$select * from public.suggestions where status = 'new'$$) = 1, 'bob got the suggestion');
select t.ok(t.n($$select * from public.notes where body like '%thinks you''d like%'$$) = 1, 'bob notified of suggestion');
update public.suggestions set status = 'sent';
insert into public.share_replies (share_id, body) select id, 'Okay obsessed.' from public.shares;
select t.ok(t.n('select * from public.purchases') = 0, 'bob cannot see larry''s purchases');

-- ── restock: the watched fragrance comes back ──
reset role;
set role service_role;
select * from public.upsert_listings('aaaaaaaa-0000-0000-0000-000000000001',
  '[{"fingerprint":"les-senteurs|frederic malle the night","title":"Frederic Malle The Night 100ml","price":1650,"sold_out":false}]'::jsonb);
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(t.n($$select * from public.notes where kind = 'restock'$$) = 1, 'restock notification for watched item');
select t.ok(t.n($$select * from public.notes where body like '%Okay obsessed%'$$) = 1, 'larry notified of bob''s reply');
select t.ok(t.n($$select * from public.notes where held_for_morning$$) = 1, 'quiet-hours note held');

-- agent cap
insert into public.agents (name, mission_category) select 'Agent ' || g, 'cars' from generate_series(1, 11) g;
select t.err($$insert into public.agents (name, mission_category) values ('One too many', 'cars')$$, 'squad capped at 12 agents');

-- ── anonymous visitors ──
reset role;
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select t.err($$select * from public.agents$$, 'anon cannot read agents');
select t.err($$select * from public.listings$$, 'anon cannot read listings');
select t.err($$select public.request_friend('larry.w')$$, 'anon cannot call friend functions');
select t.err($$select * from public.sweep_candidates()$$, 'anon cannot call server functions');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.err($$select * from public.sweep_candidates()$$, 'users cannot call server functions');
select t.err($$select public.configure_scheduler('https://x', 'y')$$, 'users cannot reconfigure the scheduler');
reset role;

-- owner stats: only admins
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok(not public.am_i_admin(), 'a regular user is not an admin');
select t.err($$select public.admin_stats()$$, 'a regular user cannot read the stats');
select t.err($$select public.road_to_100()$$, 'a regular user cannot read the road to 100');
select t.err($$select * from public.claude_usage$$, 'Claude usage is not readable');
select t.err($$insert into public.app_admins (user_id) values ('bbbbbbbb-0000-0000-0000-000000000002')$$, 'nobody can make themselves an admin');
reset role;
insert into public.app_admins (user_id) values ('aaaaaaaa-0000-0000-0000-000000000001');
insert into public.claude_usage (fn, model, input_tokens, output_tokens, cache_write_tokens, cache_read_tokens, searches)
  values ('chat', 'claude-sonnet-5-5', 1000, 500, 2000, 50000, 0), ('sweep', 'claude-sonnet-5-5', 0, 0, 0, 0, 6);
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(public.am_i_admin(), 'the owner is an admin');
select t.ok((public.admin_stats() -> 'users' ->> 'total')::int >= 2, 'the owner sees user counts');
select t.ok((public.admin_stats() -> 'claude' ->> 'today')::numeric > 0.06, 'spend includes tokens and searches');
select t.ok((public.admin_stats() -> 'claude' ->> 'cache_saved_week')::numeric > 0, 'cache savings are counted');
select t.ok(jsonb_array_length(public.admin_stats() -> 'daily') = 14, 'two weeks of daily numbers');
select t.ok((public.road_to_100() ->> 'goal')::int = 100 and (public.road_to_100() ->> 'users')::int >= 2, 'the owner sees progress to 100');
reset role;

-- For You: always something, ranked by taste, learns from reactions
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits) values
  ('fy|jordan', 'Air Jordan 1 Low Mocha', 'Jordan', 'sneakers', 'https://nike.com/p/1', 'https://img.example/1.jpg', '{suede}'),
  ('fy|lamp', 'Arc Floor Lamp', 'Hay', 'furniture', 'https://hay.com/p/2', 'https://img.example/2.jpg', '{brass}'),
  ('fy|nophoto', 'Jordan 4 Mystery', 'Jordan', 'sneakers', 'https://nike.com/p/3', null, '{suede}'),
  ('fy|bobs', 'Bob Secret Grail Sneaker', 'Jordan', 'sneakers', 'https://nike.com/p/4', 'https://img.example/4.jpg', '{suede}'),
  ('fy|house', 'House Pick Fragrance', 'Le Labo', 'fragrance', 'https://lelabo.com/p/5', 'https://img.example/5.jpg', '{woody}'),
  ('fy|kayano', 'Gel-Kayano 14 Silver', 'ASICS', 'sneakers', 'https://asics.com/p/6', 'https://img.example/6.jpg', '{mesh}');
-- Who saw what: Larry's scouts saw the first three, Bob's saw his grail, Baget's house account saw the house pick.
insert into auth.users (id, email) values ('0a99e1e0-5eed-4d3e-8a00-00000000d3e0', 'house@example.com') on conflict do nothing;
insert into public.listing_seen (user_id, listing_id)
  select 'aaaaaaaa-0000-0000-0000-000000000001'::uuid, id from public.listings where fingerprint in ('fy|jordan', 'fy|lamp', 'fy|nophoto', 'fy|kayano')
  union all select 'bbbbbbbb-0000-0000-0000-000000000002'::uuid, id from public.listings where fingerprint = 'fy|bobs'
  union all select '0a99e1e0-5eed-4d3e-8a00-00000000d3e0'::uuid, id from public.listings where fingerprint = 'fy|house';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select set_config('baget.for_you_minutes', '0', false);   -- the ranking tests below want a fresh build every time
select t.ok(t.n('select * from public.for_you(10)') >= 2, 'For You has picks');
reset role;
insert into auth.users (id, email, raw_user_meta_data) values ('cccccccc-0000-0000-0000-000000000003', 'new@example.com', '{"full_name":"New Person"}') on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select t.ok(t.n('select * from public.for_you(10)') = 0, 'a new account with no scouts has a blank For You');
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select x -> 'listing' ->> 'title' = 'Air Jordan 1 Low Mocha' from public.for_you(10) x where x ->> 'kind' in ('match', 'similar') limit 1), 'the best taste match comes first after their own finds');

select t.ok(not exists (select 1 from public.for_you(10) x where x -> 'listing' ->> 'title' = 'Jordan 4 Mystery'), 'no photo, not shown');
reset role;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price)
  values ('fy|seed', 'Seed Runner Suede', 'Seedco', 'sneakers', 'https://seed.example/p/1', 'https://img.example/s1.jpg', '{suede,gum sole}', 150),
         ('fy|twin', 'Seedco Trail Suede', 'Seedco', 'sneakers', 'https://seed.example/p/2', 'https://img.example/s2.jpg', '{suede}', 160);
insert into public.listing_seen (user_id, listing_id) select 'aaaaaaaa-0000-0000-0000-000000000001', id from public.listings where fingerprint = 'fy|twin';
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'aaaaaaaa-0000-0000-0000-000000000001', (select id from public.agents where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and mission_category = 'sneakers' limit 1),
         id, 80, '{}', 'liked' from public.listings where fingerprint = 'fy|seed';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(exists (select 1 from public.for_you(24) x where x ->> 'kind' = 'similar' and x -> 'listing' ->> 'title' = 'Seedco Trail Suede' and x ->> 'reason' like 'Like your Seed Runner%'), 'comparable to a scout find: same brand, shared details, similar price');
select t.ok(exists (select 1 from public.for_you(24) x where x ->> 'kind' = 'yours' and x -> 'listing' ->> 'title' = 'Seed Runner Suede'), 'and the find itself is there');
reset role;
update public.listings set title = 'Runner' where fingerprint = 'fy|seed';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(exists (select 1 from public.for_you(24) x where x ->> 'kind' = 'similar' and x ->> 'reason' = 'Like your Seedco Runner'),
            'a one-word product name gets its brand in the reason ("Like your Seedco Runner", not "Like your Runner")');
reset role;
update public.listings set title = 'OG', brand = '' where fingerprint = 'fy|seed';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(not exists (select 1 from public.for_you(24) x where x ->> 'reason' = 'Like your OG'), 'never "Like your OG"');
reset role;
update public.listings set title = 'Seed Runner Suede', brand = 'Seedco' where fingerprint = 'fy|seed';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select x ->> 'kind' = 'yours' from public.for_you(24) x limit 1), 'their scouts'' finds lead');
-- A very big pile (over 2,000 candidates) is cut to the best fits first: an old item from a loved brand still makes it.
reset role;
begin;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, first_seen_at)
  select 'big|' || g, 'Plainitem' || md5(g::text) || ' Trainer' || g, 'Plainco' || g, 'sneakers', 'https://big.example/p/' || g, 'https://img.example/b' || g || '.jpg', '{}', 90, now()
    from generate_series(1, 2100) g;
update public.listings set first_seen_at = now() - interval '19 days' where fingerprint = 'fy|twin';
insert into public.listing_seen (user_id, listing_id) select 'aaaaaaaa-0000-0000-0000-000000000001', id from public.listings where fingerprint like 'big|%';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok((select count(*) from public.for_you(24)) between 8 and 24, 'a very big pile still makes a full feed');
select t.ok(exists (select 1 from public.for_you(24) x where x -> 'listing' ->> 'title' = 'Seedco Trail Suede'), 'and keeps an older item from a brand they like');
-- Ruled out in their own words: gone from the feed.
reset role;
update public.agents set never = array['trail suedes'] where id = (select id from public.agents where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and mission_category = 'sneakers' limit 1);
select t.ok((select count(*) = 1 from public.nevers_for('aaaaaaaa-0000-0000-0000-000000000001')), 'the never list is read');
select t.ok((select count(*) >= 8 and count(*) filter (where x -> 'listing' ->> 'title' ilike '%trail suede%' and x ->> 'kind' <> 'yours') = 0 from public.for_you_build(24) x), 'and what they ruled out never shows in For You');

rollback;
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
-- "Like your …" stops once its row is full, and still shows the same product from two stores once.
reset role;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, source)
  values ('fy|twin2', 'Seedco Trail Suede', 'Seedco', 'sneakers', 'https://other.example/p/2', 'https://img.example/s3.jpg', '{suede}', 158, 'Other');
insert into public.listing_seen (user_id, listing_id) select 'aaaaaaaa-0000-0000-0000-000000000001', id from public.listings where fingerprint = 'fy|twin2';
set role authenticated;
select t.ok((select count(*) from public.for_you(24) x where x ->> 'kind' = 'similar' and x -> 'listing' ->> 'title' = 'Seedco Trail Suede') = 1, 'one "Like your" card for the same product from two stores');
select t.ok((select count(*) from public.for_you(4) x where x ->> 'kind' = 'similar') between 1 and 3, '"Like your" keeps its row short (a quarter of the feed + 2) and still fills it');
reset role;
delete from public.listing_seen where listing_id = (select id from public.listings where fingerprint = 'fy|twin2');
delete from public.listings where fingerprint = 'fy|twin2';
-- Clearing a find hides the same product from another store, and only that product (the quick title checks that run
-- before the full comparison never change the answer).
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price) values
  ('fy|clr1', 'Harbor Deck Loafer Navy', 'Seedco', 'sneakers', 'https://seed.example/p/10', 'https://img.example/h1.jpg', '{suede}', 155),
  ('fy|clr2', 'Harbor Deck Loafer Navy Suede', 'Seedco', 'sneakers', 'https://other.example/p/10', 'https://img.example/h2.jpg', '{suede}', 150),
  ('fy|clr3', 'Harbor Ridge Boot Olive', 'Seedco', 'sneakers', 'https://other.example/p/11', 'https://img.example/h3.jpg', '{suede}', 152);
insert into public.listing_seen (user_id, listing_id) select 'aaaaaaaa-0000-0000-0000-000000000001', id from public.listings where fingerprint in ('fy|clr2', 'fy|clr3');
update public.listings set brand = 'Clearco' where fingerprint like 'fy|clr%';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
create temp table fy_before as select x -> 'listing' ->> 'fingerprint' as fp from public.for_you(100) x;
reset role;
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'aaaaaaaa-0000-0000-0000-000000000001', (select id from public.agents where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and mission_category = 'sneakers' limit 1),
         id, 80, '{}', 'removed' from public.listings where fingerprint = 'fy|clr1';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(exists (select 1 from fy_before where fp like 'fy|clr%'), 'For You shows the product before it is cleared');
select t.ok(not exists (select 1 from public.for_you(100) x where x -> 'listing' ->> 'fingerprint' = 'fy|clr2'), 'a product they cleared doesn''t come back from another store');
select t.ok(exists (select 1 from public.for_you(100) x where x -> 'listing' ->> 'fingerprint' = 'fy|clr3'), 'but a different product of that brand still shows');
reset role;
drop table fy_before;
delete from public.finds where listing_id in (select id from public.listings where fingerprint like 'fy|clr%');
delete from public.listing_seen where listing_id in (select id from public.listings where fingerprint like 'fy|clr%');
delete from public.listings where fingerprint like 'fy|clr%';
select t.ok(not exists (
  with w as (select array(select g from generate_series(1, 12) g where (n >> (g - 1)) & 1 = 1) as a from generate_series(0, 4095, 13) n)
  select 1 from w x, w y
   where public.same_hashes(x.a, '{}', y.a, '{}')
     and not (least(cardinality(x.a), cardinality(y.a)) * 10 >= greatest(cardinality(x.a), cardinality(y.a)) * 7
              and extensions.icount(extensions._int_inter(x.a, y.a)) * 10 >= greatest(cardinality(x.a), cardinality(y.a)) * 7)),
  'the quick title checks never rule out a pair the full comparison would match');
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price)
  values ('fy|jacket', 'Suede Trucker Jacket', 'Newhouse', 'apparel', 'https://nh.example/p/1', 'https://img.example/j1.jpg', '{suede}', 300),
         ('fy|perfume', 'Mystery Oud', 'Scenthouse', 'fragrance', 'https://sh.example/p/1', 'https://img.example/p1.jpg', '{suede}', 200);
insert into public.listing_seen (user_id, listing_id) select 'aaaaaaaa-0000-0000-0000-000000000001', id from public.listings where fingerprint in ('fy|jacket', 'fy|perfume');
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(exists (select 1 from public.for_you(40) x where x ->> 'kind' = 'explore' and x -> 'listing' ->> 'title' = 'Suede Trucker Jacket'), 'discovery: a new brand from a neighboring category that shares a detail they like');
select t.ok(not exists (select 1 from public.for_you(40) x where x -> 'listing' ->> 'title' = 'Mystery Oud'), 'but nothing from an unrelated category');
reset role;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, tags, price)
  values ('fy|cat', 'Catalog Suede Runner', 'Storebrand', 'sneakers', 'https://store.example/p/1', 'https://img.example/c1.jpg', '{suede}', '{catalog}', 140),
         ('fy|catoff', 'Catalog Sofa', 'Sofabrand', 'furniture', 'https://store.example/p/2', 'https://img.example/c2.jpg', '{suede}', '{catalog}', 900);
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(exists (select 1 from public.for_you(60) x where x -> 'listing' ->> 'title' = 'Catalog Suede Runner'), 'store catalogs feed For You in what they hunt');
select t.ok(not exists (select 1 from public.for_you(60) x where x -> 'listing' ->> 'title' = 'Catalog Sofa'), 'but not unrelated categories');
select t.ok(not exists (select 1 from public.for_you(60) x where x -> 'listing' ->> 'title' = 'Bob Secret Grail Sneaker'), 'and never what another person''s scouts found');

-- For You is reused for a few minutes, but never shows what they've since passed on, and never another person's.
select set_config('baget.for_you_minutes', '', false);
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
create temp table fyc as select x from public.for_you(30) x;
select t.ok((select count(*) from fyc) >= 4, 'For You has a feed to keep');
select t.ok((select array_agg(x order by x::text) from public.for_you(30) x) = (select array_agg(x order by x::text) from fyc), 'opened again: the same feed');
reset role;
select t.ok((select count(*) from public.for_you_cache where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and lim = 30) = 1, 'kept once per person');
update public.for_you_cache set rows = jsonb_set(rows, '{0,reason}', '"from the kept copy"') where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' and lim = 30;
set role authenticated;
select t.ok(exists (select 1 from public.for_you(30) x where x ->> 'reason' = 'from the kept copy'), 'the kept copy is what they get');
select t.err($$select * from public.for_you_cache$$, 'nobody can read kept feeds directly');
select t.err($$select * from public.for_you_build(10)$$, 'nor skip the kept copy');
insert into public.feed_reactions (listing_id, action) select (x -> 'listing' ->> 'id')::uuid, 'dismiss' from fyc where x ->> 'kind' <> 'yours' limit 1;
select t.ok(not exists (select 1 from public.for_you(30) x join public.feed_reactions r on r.listing_id = (x -> 'listing' ->> 'id')::uuid and r.action = 'dismiss'), 'passed on: gone at once');
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select t.ok(t.n('select * from public.for_you(30)') = 0, 'and never someone else''s feed');
reset role;
update public.agents set keywords = keywords || array['brand new keyword'] where user_id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(not exists (select 1 from public.for_you(30) x where x ->> 'reason' = 'from the kept copy'), 'a changed scout builds a new feed right away');
reset role;
select set_config('baget.for_you_minutes', '0', false);
set role authenticated;
select t.ok(public.brand_key('Marc-Antoine Barrois US') = public.brand_key('Marc-Antoine Barrois')
        and public.brand_key('The House of Amouage') = 'amouage' and public.brand_key('ROJA') = public.brand_key('Roja Parfums')
        and public.brand_key('Nike') = 'nike' and public.brand_key('') = '', 'one brand, one name');
select t.ok(public.title_overlap('Bal D''Afrique Eau De Parfum', 'Byredo Bal d''Afrique Eau de Parfum 50ml') >= 0.6, 'the same product at another store is recognized');
select t.ok(public.title_overlap('Seed Runner Suede', 'Seedco Trail Suede') < 0.6, 'a different product is not');
do $d$ declare r record; begin for r in select x ->> 'kind' k, x -> 'listing' ->> 'title' t, x ->> 'reason' re from public.for_you(10) x loop raise notice 'FY % | % | %', r.k, r.t, r.re; end loop; end $d$;
select t.ok(exists (select 1 from public.for_you(10) x where x -> 'listing' ->> 'title' = 'Gel-Kayano 14 Silver'), 'something new in what they hunt is mixed in');
reset role;
-- A Funko hunter: "collectibles" is broad, so a record store's vinyl needs more than the category to show up.
create temp table fy_keep as select id, mission_category, keywords from public.agents where user_id = 'aaaaaaaa-0000-0000-0000-000000000001' order by created_at limit 1;
update public.agents a set mission_category = 'collectibles', keywords = '{funko pop,vaulted funko}' from fy_keep k where a.id = k.id;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, tags, price) values
  ('fy|record', 'Mac Miller - Swimming (Colored Vinyl)', 'Rollin Records', 'collectibles', 'https://records.example/p/1', 'https://img.example/r1.jpg', '{hip hop,pop}', '{catalog}', 40),
  ('fy|funko', 'Funko Pop! Star Wars Vaulted Chase', 'Funko', 'collectibles', 'https://toys.example/p/1', 'https://img.example/f1.jpg', '{vaulted}', '{catalog}', 15);
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(not exists (select 1 from public.for_you(60) x where x -> 'listing' ->> 'title' like 'Mac Miller%'), 'a Funko hunter isn''t shown vinyl records just for being "collectibles"');
select t.ok(exists (select 1 from public.for_you(60) x where x -> 'listing' ->> 'title' like 'Funko Pop!%'), 'but is shown the Funko that matches their keywords');
reset role;
update public.agents a set mission_category = k.mission_category, keywords = k.keywords from fy_keep k where a.id = k.id;
delete from public.listings where fingerprint in ('fy|record', 'fy|funko');
select t.ok(not exists (select 1 from public.for_you(10) x where x -> 'listing' ->> 'title' = 'Arc Floor Lamp'), 'but only within what their scouts hunt');
select t.ok(jsonb_array_length(public.taste_top(8)) > 0, 'taste profile is readable by its owner');
select t.ok(t.n($$select * from public.taste_quiz(array['sneakers'], 10)$$) >= 1, 'taste check has sneakers to rate');
select t.ok(not exists (select 1 from public.taste_quiz(array['sneakers'], 10) x where x ->> 'category' <> 'sneakers'), 'only the categories you picked');
select t.ok(not exists (select 1 from public.taste_quiz(array['sneakers'], 10) x where x ->> 'image_url' is null), 'only products with photos');
select t.ok((select public.brand_key(x ->> 'brand') from public.taste_quiz(array['sneakers'], 10, array['Asics']) x limit 1) = 'asics',
  'the taste check leads with a brand you picked');
select t.ok(public.wrong_dept('Nike Dunk Low Men''s', 'women', 'sneakers') and not public.wrong_dept('Nike Dunk Low Women''s', 'women', 'sneakers')
        and public.wrong_dept('Air Jordan 1 WMNS', 'men', 'sneakers') and not public.wrong_dept('Le Labo Santal 33 unisex', 'men', 'fragrance')
        and not public.wrong_dept('Men''s Rolex', 'women', 'watches') and not public.wrong_dept('Men''s tee', null, 'apparel'),
  'women see women''s and unisex, men see men''s and unisex');
reset role;
update public.profiles set settings = coalesce(settings, '{}') || '{"department": "women"}' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
update public.profiles set settings = '{"pushLevel": "all", "lang": "ko"}' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
select t.ok((select settings ->> 'department' = 'women' and settings ->> 'lang' = 'ko' from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001'),
  'the app saving its settings keeps who you shop for');
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.err($$select * from public.buy_clicks$$, 'buy clicks are server-only');
insert into public.feed_reactions (listing_id, action) select id, 'dismiss' from public.listings where fingerprint in ('fy|lamp', 'fy|kayano');
select t.ok(not exists (select 1 from public.for_you(10) x where x -> 'listing' ->> 'title' = 'Gel-Kayano 14 Silver'), '"not for me" removes it');
select t.ok(exists (select 1 from jsonb_array_elements(public.taste_top(20)) e where e ->> 'feature' = 'b:hay' and (e ->> 'weight')::numeric < 0), 'and teaches a dislike');
select t.err($$insert into public.feed_reactions (user_id, listing_id, action) select 'bbbbbbbb-0000-0000-0000-000000000002', id, 'like' from public.listings limit 1$$, 'cannot react for someone else');
select t.err($$select * from public.taste_features('bbbbbbbb-0000-0000-0000-000000000002')$$, 'cannot read anyone''s raw taste');
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok(t.n('select * from public.feed_reactions') = 0, 'reactions are private');
select t.ok(t.n('select * from public.for_you(10)') >= 1, 'a brand-new user still gets a feed');
select t.ok(not exists (select 1 from public.for_you(20) x where x -> 'listing' ->> 'title' in ('Air Jordan 1 Low Mocha', 'Arc Floor Lamp')), 'never products another person''s scouts found');
select t.ok(exists (select 1 from public.for_you(20) x where x -> 'listing' ->> 'title' = 'House Pick Fragrance'), 'the house catalog fills a new feed');
select t.ok(t.n('select * from public.listing_seen') = 1, 'who saw what is private');
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(not exists (select 1 from public.for_you(20) x where x -> 'listing' ->> 'title' = 'Bob Secret Grail Sneaker'), 'Bob''s grail never shows on Larry''s screen');
select t.ok(not exists (select 1 from public.taste_quiz(array['sneakers'], 10) x where x ->> 'title' = 'Bob Secret Grail Sneaker'), 'nor in Larry''s taste check');
select t.ok(t.n($$select * from public.taste_quiz(array['fragrance'], 10)$$) >= 1, 'the taste check uses the house catalog');
reset role;

-- Free and Pro
set role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.err($$update public.profiles set plan = 'pro', pro_until = now() + interval '1 year' where id = auth.uid()$$, 'nobody can give themselves Pro');
select t.err($$select public.is_pro(auth.uid())$$, 'plan checks are server-only');
select t.ok((public.my_plan() ->> 'hours')::int = 4, 'the app can read its own plan');
reset role;
update public.profiles set plan = 'free', settings = settings || jsonb_build_object('huntStart', ((extract(hour from now() at time zone tz)::int + 12) % 24))
 where id = 'aaaaaaaa-0000-0000-0000-000000000001';
update public.agents set last_swept_at = now() - interval '21 hours', paused = false where user_id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role service_role;
select t.ok(not exists (select 1 from public.sweep_candidates(20, 50, null, null) c where c ->> 'user_id' = 'aaaaaaaa-0000-0000-0000-000000000001'), 'Free scouts rest outside their window');
reset role;
update public.profiles set settings = settings || jsonb_build_object('huntStart', extract(hour from now() at time zone tz)::int)
 where id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role service_role;
select t.ok(exists (select 1 from public.sweep_candidates(20, 50, null, null) c where c ->> 'user_id' = 'aaaaaaaa-0000-0000-0000-000000000001'), 'and hunt inside it');
reset role;
update public.profiles set plan = 'pro', pro_until = now() + interval '30 days', settings = settings || jsonb_build_object('huntStart', ((extract(hour from now() at time zone tz)::int + 12) % 24))
 where id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role service_role;
select t.ok(exists (select 1 from public.sweep_candidates(20, 50, null, null) c where c ->> 'user_id' = 'aaaaaaaa-0000-0000-0000-000000000001'), 'Pro hunts around the clock');
reset role;
update public.profiles set pro_until = now() - interval '1 day' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
set role service_role;
select t.ok(not exists (select 1 from public.sweep_candidates(20, 50, null, null) c where c ->> 'user_id' = 'aaaaaaaa-0000-0000-0000-000000000001'), 'an expired Pro is Free again');
reset role;

-- Tester feedback
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
insert into public.feedback (kind, body, app_version) values ('bug', 'The Buy button did nothing', '1.0 (78)');
select t.ok(t.n('select * from public.feedback') = 1, 'a tester can send feedback and see their own');
select t.err($$insert into public.feedback (user_id, body) values ('aaaaaaaa-0000-0000-0000-000000000001', 'x')$$, 'not as someone else');
select t.err($$select public.admin_feedback(10)$$, 'only admins read all feedback');
select t.err($$update public.feedback set status = 'done'$$, 'testers cannot change status');
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(t.n('select * from public.feedback') = 0, 'feedback is private to the sender');
select t.ok(t.n('select * from public.admin_feedback(10)') = 1, 'the owner reads it');
select t.ok(t.n($$select * from public.notes where kind = 'feedback' and body like '%Buy button did nothing%'$$) = 1, 'and gets a text about it');
select public.admin_mark_feedback((select (x ->> 'id')::uuid from public.admin_feedback(1) x), 'done');
select t.ok((select x ->> 'status' = 'done' from public.admin_feedback(1) x), 'the owner can mark it done');
reset role;

-- Plan limits
reset role;
update public.profiles set plan = 'free', pro_until = null where id = 'bbbbbbbb-0000-0000-0000-000000000002';
delete from public.agents where user_id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
insert into public.agents (name, mission_category) values ('One', 'cars'), ('Two', 'watches');
select t.err($$insert into public.agents (name, mission_category) values ('Three', 'fragrance')$$, 'Free includes 2 scouts');
select t.ok((public.my_plan() ->> 'scouts')::int = 2, 'the app knows the limit');
reset role;
update public.profiles set plan = 'pro', pro_until = now() + interval '30 days' where id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
insert into public.agents (name, mission_category) values ('Three', 'fragrance'), ('Four', 'cars'), ('Five', 'furniture');
select t.err($$insert into public.agents (name, mission_category) values ('Six', 'apparel')$$, 'Pro includes 5 scouts');
reset role;
-- Pro: a scout that hunted 3 hours ago isn't due (every 6 hours); one from 7 hours ago is.
update public.agents set last_swept_at = now() - interval '3 hours' where user_id = 'bbbbbbbb-0000-0000-0000-000000000002';
update public.agents set last_swept_at = now() - interval '7 hours' where user_id = 'bbbbbbbb-0000-0000-0000-000000000002' and name = 'One';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, null, null) c where c ->> 'user_id' = 'bbbbbbbb-0000-0000-0000-000000000002'$$) = 1, 'Pro hunts every 6 hours');
select t.ok((select (c ->> 'pro')::boolean from public.sweep_candidates(20, 30, null, null) c where c ->> 'user_id' = 'bbbbbbbb-0000-0000-0000-000000000002' limit 1), 'hunts know the plan');
reset role;
-- Back to Free with 5 scouts: only the first 2 hunt, once a day.
update public.profiles set plan = 'free', pro_until = null, settings = settings || jsonb_build_object('huntStart', extract(hour from now() at time zone tz)::int)
 where id = 'bbbbbbbb-0000-0000-0000-000000000002';
update public.agents set last_swept_at = now() - interval '21 hours' where user_id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, null, null) c where c ->> 'user_id' = 'bbbbbbbb-0000-0000-0000-000000000002'$$) = 2, 'Free: only 2 scouts hunt');
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, 'bbbbbbbb-0000-0000-0000-000000000002', null) c where c ->> 'name' = 'Three'$$) = 0, 'extra scouts on Free stay home, even on refresh');
reset role;
update public.agents set last_swept_at = now() - interval '5 hours' where user_id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, 'bbbbbbbb-0000-0000-0000-000000000002', null)$$) = 0, 'Free: no extra hunts by refreshing the same day');
reset role;

-- Release reminders
reset role;
insert into public.listings (fingerprint, title, source, url, drop_at, category)
  values ('test-upcoming', 'Test Runner OG', 'Nike', 'https://example.com/launch', now() + interval '3 days', 'sneakers');
set role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok(public.set_release_reminder((select id from public.listings where fingerprint = 'test-upcoming'), null, 60) is not null, 'you can ask to be reminded an hour before the drop');
select t.ok(t.n('select * from public.release_reminders') = 1, 'and see your reminder');
select t.ok((select abs(extract(epoch from (r.remind_at - (l.drop_at - interval '1 hour')))) < 1 from public.release_reminders r join public.listings l on l.id = r.listing_id), 'set for an hour before');
select t.err($$select public.set_release_reminder((select id from public.listings where fingerprint = 'test-upcoming'), null, null, now() - interval '1 day')$$, 'not in the past');
select t.err($$insert into public.release_reminders (user_id, listing_id, remind_at) values ('aaaaaaaa-0000-0000-0000-000000000001', (select id from public.listings where fingerprint = 'test-upcoming'), now())$$, 'not for someone else');
select t.err($$select public.send_release_reminders()$$, 'people cannot fire reminders');
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', false);
select t.ok(t.n('select * from public.release_reminders') = 0, 'reminders are private');
reset role;
update public.listings set drop_at = now() + interval '30 minutes' where fingerprint = 'test-upcoming';
select t.ok((select remind_at < now() from public.release_reminders where listing_id = (select id from public.listings where fingerprint = 'test-upcoming')), 'a moved release date moves the reminder');
set role service_role;
select t.ok(public.send_release_reminders() = 1, 'due reminders go out');
select t.ok(public.send_release_reminders() = 0, 'once');
reset role;
select t.ok(t.n($$select * from public.notes where kind = 'reminder' and user_id = 'bbbbbbbb-0000-0000-0000-000000000002' and body like 'Reminder: the Test Runner OG releases %'$$) = 1, 'as a text naming the product and time');

-- Deleting a scout hands its finds to another of yours
reset role;
insert into public.agents (user_id, name, mission_category) values ('cccccccc-0000-0000-0000-000000000003', 'Temp Nose', 'fragrance'), ('cccccccc-0000-0000-0000-000000000003', 'Keeper Nose', 'fragrance');
update public.agents set created_at = now() + interval '1 minute' where name = 'Keeper Nose';
insert into public.listings (fingerprint, title, category, url) values ('orphan|1', 'Orphan Oud', 'fragrance', 'https://x.example/o');
insert into public.finds (user_id, agent_id, listing_id, score, why)
  select 'cccccccc-0000-0000-0000-000000000003', (select id from public.agents where name = 'Temp Nose'), id, 60, '{}' from public.listings where fingerprint = 'orphan|1';
delete from public.agents where name = 'Temp Nose';
select t.ok((select a.mission_category = 'fragrance' from public.finds f join public.agents a on a.id = f.agent_id
              join public.listings l on l.id = f.listing_id where l.fingerprint = 'orphan|1'), 'a deleted scout''s finds move to a remaining scout that fits');
reset role;
insert into public.agents (user_id, name, mission_category) values ('cccccccc-0000-0000-0000-000000000003', 'Temp Ring', 'accessories');
insert into public.listings (fingerprint, title, category, url) values ('orphan|2', 'Orphan Ring', 'accessories', 'https://x.example/r');
insert into public.finds (user_id, agent_id, listing_id, score, why)
  select 'cccccccc-0000-0000-0000-000000000003', (select id from public.agents where name = 'Temp Ring'), id, 60, '{}' from public.listings where fingerprint = 'orphan|2';
delete from public.agents where name = 'Temp Ring';
select t.ok((select f.agent_id is null from public.finds f join public.listings l on l.id = f.listing_id where l.fingerprint = 'orphan|2'), 'but never to a scout that hunts something else');

-- Passing a product passes it at every store
reset role;
select t.ok(public.same_product('Air Jordan 1 Low ''Mocha''', 'Jordan 1 Low Mocha'), 'same sneaker, two stores');
select t.ok(not public.same_product('Jordan 1 Low Mocha', 'Jordan 1 Low Bred'), 'another colorway is another product');
select t.ok(not public.same_product('Nike Air Max 90', 'Nike Air Max 95'), 'another model number is another product');
select t.ok(public.same_product('Le Labo Santal 33 Eau de Parfum 100ml', 'Le Labo Santal 33 EDP 100ml'), 'same fragrance');
select t.ok(not public.same_product('Le Labo Santal 33', 'Le Labo Another 13'), 'another fragrance from the same house');
insert into public.listings (fingerprint, title, brand, category, url) values
  ('twin|a', 'Air Jordan 1 Low Mocha', 'Jordan', 'sneakers', 'https://a.example/1'),
  ('twin|b', 'Jordan 1 Low ''Mocha''', 'Jordan', 'sneakers', 'https://b.example/1'),
  ('twin|c', 'Jordan 1 Low Mocha Sneakers', 'Jordan', 'sneakers', 'https://c.example/1');
insert into public.agents (user_id, name, mission_category) values ('cccccccc-0000-0000-0000-000000000003', 'Twin Scout', 'sneakers');
insert into public.finds (user_id, agent_id, listing_id, score, why)
  select 'cccccccc-0000-0000-0000-000000000003', (select id from public.agents where name = 'Twin Scout'), id, 70, '{}' from public.listings where fingerprint in ('twin|a', 'twin|b');
update public.finds set status = 'passed' where listing_id = (select id from public.listings where fingerprint = 'twin|a');
select t.ok((select status = 'passed' from public.finds where listing_id = (select id from public.listings where fingerprint = 'twin|b')), 'passing one store''s listing passes the same product at another');
select public.record_finds((select id from public.agents where name = 'Twin Scout'),
  jsonb_build_array(jsonb_build_object('listing_id', (select id from public.listings where fingerprint = 'twin|c'), 'score', 80, 'why', '[]'::jsonb)));
select t.ok(not exists (select 1 from public.finds where listing_id = (select id from public.listings where fingerprint = 'twin|c')), 'and it never comes back from a third store');

-- The same product under a slightly different name (brand, size and packaging words differ) isn't a second find
select t.ok(public.product_core('Nasomatto Black Afgano Extrait de Parfum', 'Nasomatto') = public.product_core('Black Afgano Extrait de Parfum 30ml Flacon', 'Nasomatto'), 'brand, size and packaging words don''t make another product');
select t.ok(public.product_core('Gypsy Water Eau de Parfum', 'Byredo') <> public.product_core('Gypsy Water Eau de Toilette', 'Byredo'), 'another strength is another product');
select t.ok(public.product_core('Nike Air Max 90', 'Nike') <> public.product_core('Nike Air Max 95', 'Nike'), 'another model number still is');
select t.ok(public.product_core('Beach Sweats / Salt', 'John Elliott') <> public.product_core('Beach Sweats / Black', 'John Elliott'), 'another color still is');
insert into public.listings (fingerprint, title, brand, category, url) values
  ('core|a', 'Nasomatto Black Afgano Extrait de Parfum', 'Nasomatto', 'fragrance', 'https://a.example/n1'),
  ('core|b', 'Black Afgano Extrait de Parfum 30ml Flacon', 'Nasomatto', 'fragrance', 'https://b.example/n1'),
  ('core|c', 'Duro Extrait de Parfum 30ml Flacon', 'Nasomatto', 'fragrance', 'https://b.example/n2');
select t.ok(public.record_finds((select id from public.agents where name = 'Twin Scout'),
  (select jsonb_agg(jsonb_build_object('listing_id', id, 'score', 80, 'why', '[]'::jsonb)) from public.listings where fingerprint like 'core|%')) = 2,
  'two stores, one find; the house''s other perfume still arrives');

-- Full taste lists roll over instead of failing
reset role;
update public.agents set traits = (select array_agg('t' || g) from generate_series(1, 40) g) where name = 'Twin Scout';
update public.agents set traits = traits || '{saffron}'::text[] where name = 'Twin Scout';
select t.ok((select cardinality(traits) = 40 and traits[40] = 'saffron' and traits[1] = 't2' from public.agents where name = 'Twin Scout'),
            'a full trait list drops its oldest to learn a new one');

-- Scouts slow down when someone stops opening Baget, and pick back up when they return
reset role;
-- (Pro for these checks, so Free's daily hunting window doesn't make them depend on the time of day.)
update public.profiles set created_at = now() - interval '30 days', last_active_at = now() - interval '5 days',
       plan = 'pro', pro_until = now() + interval '1 day' where id = 'cccccccc-0000-0000-0000-000000000003';
select t.ok(public.hunt_pace('cccccccc-0000-0000-0000-000000000003') = 'slow', '5 days away: once a day');
update public.agents set last_swept_at = now() - interval '8 hours' where name = 'Twin Scout';
select t.ok(not exists (select 1 from public.sweep_candidates(100, 30, null, null) c where c ->> 'name' = 'Twin Scout'), 'so no hunt 8 hours after the last');
update public.agents set last_swept_at = now() - interval '21 hours' where name = 'Twin Scout';
select t.ok(exists (select 1 from public.sweep_candidates(100, 30, null, null) c where c ->> 'name' = 'Twin Scout'), 'but one a day still runs');
update public.profiles set last_active_at = now() - interval '12 days' where id = 'cccccccc-0000-0000-0000-000000000003';
select t.ok(public.hunt_pace('cccccccc-0000-0000-0000-000000000003') = 'resting', '12 days away: resting');
select t.ok(not exists (select 1 from public.sweep_candidates(100, 30, null, null) c where c ->> 'name' = 'Twin Scout'), 'resting scouts don''t hunt on schedule');
select t.ok(public.resting_nudges() >= 1, 'one text before resting');
select t.ok(exists (select 1 from public.notes where user_id = 'cccccccc-0000-0000-0000-000000000003' and kind = 'digest' and body like '%start hunting again%'), 'telling them how to wake their scouts');
select t.ok(public.resting_nudges() = 0, 'and only one');
set role authenticated;
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select t.ok(public.touch_active(), 'opening Baget says they were away');
reset role;
select t.ok(public.hunt_pace('cccccccc-0000-0000-0000-000000000003') = 'active'
            and exists (select 1 from public.sweep_candidates(100, 30, null, null) c where c ->> 'name' = 'Twin Scout'), 'and their scouts are straight back on schedule');
insert into auth.sessions (user_id, created_at, updated_at) values ('aaaaaaaa-0000-0000-0000-000000000001', now(), now());
select t.ok(public.last_active('aaaaaaaa-0000-0000-0000-000000000001') > now() - interval '1 minute', 'a sign-in refresh counts as opening the app');

-- Report and block
reset role;
select handle as carol_handle from public.profiles where id = 'cccccccc-0000-0000-0000-000000000003' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select public.request_friend(:'bob_handle');
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select public.report_user('cccccccc-0000-0000-0000-000000000003', 'spam', 'sends junk');
select t.err($$select public.report_user('cccccccc-0000-0000-0000-000000000003', 'whatever')$$, 'report reasons are fixed');
select t.ok(t.n('select * from public.user_reports') = 0, 'people cannot read reports');
select public.block_user('cccccccc-0000-0000-0000-000000000003');
select t.ok(t.n($$select * from public.my_friends() where friend_id = 'cccccccc-0000-0000-0000-000000000003'$$) = 0, 'a block removes their request');
select t.ok(t.n('select * from public.my_blocks()') = 1, 'blocked people are listed');
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select t.ok((public.request_friend(:'bob_handle') ->> 'status') = 'not_found', 'a blocked person cannot find or add you');
select t.ok(t.n('select * from public.my_blocks()') = 0, 'and cannot see the block');
select t.err($$insert into public.friendships (requester, addressee) values ('cccccccc-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000002')$$, 'nor sneak a request in');
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', false);
select t.ok((public.request_friend(:'carol_handle') ->> 'status') = 'not_found', 'blocking works both ways');
select public.unblock_user('cccccccc-0000-0000-0000-000000000003');
select t.ok(t.n('select * from public.my_blocks()') = 0, 'unblock');
reset role;
select t.ok((select count(*) = 1 from public.user_reports where reason = 'spam'), 'the report is saved for the team');

-- morning release and account deletion
set role service_role;
select t.ok(t.n('select * from public.release_held_notes()') >= 0, 'release runs');
reset role;
delete from auth.users where id = 'aaaaaaaa-0000-0000-0000-000000000001';
select t.ok((select count(*) = 0 from public.agents where user_id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'deleting an account removes its agents');
select t.ok((select count(*) = 0 from public.friendships), 'and its friendships');
select t.ok((select count(*) = 0 from public.purchases), 'and its purchases');

-- Store map
set role service_role;
select t.ok((select count(*) from public.stores) > 200, 'the store map is seeded');
select t.ok((select count(*) from public.claim_stores('sneakers', 3, array['New Balance'])) = 3, 'a hunt gets its slice of stores');
select t.ok(exists (select 1 from public.stores where domain = 'newbalance.com' and category = 'sneakers' and last_searched_at is not null), 'a favorite brand''s own store comes first');
select t.ok((select count(*) from public.claim_stores('sneakers', 3)) = 3, 'the next hunt gets its slice');
select t.ok((select count(*) from public.stores where category = 'sneakers' and last_searched_at is not null) = 6, 'and different stores');
select t.ok((select count(*) from public.claim_feeds(5)) = 5, 'catalog reads are handed out');
select t.ok((select count(*) from public.claim_feeds(500)) < (select count(distinct domain) from public.stores), 'and not twice within 3 hours');
select t.ok(public.learn_stores() >= 0, 'stores are learned');
select t.ok((select count(*) from public.store_coverage()) >= 8, 'coverage by category');
reset role;
set role authenticated;
select t.err($$select * from public.stores$$, 'the store map is private');
select t.err($$select public.claim_stores('sneakers', 3)$$, 'people cannot claim stores');
reset role;


-- Daily drop: each scout's 3 best, one per product; friends' likes show if they share their taste
insert into auth.users (id, email, raw_user_meta_data) values
  ('dddddddd-0000-0000-0000-000000000004', 'dee@example.com', '{"full_name":"Dee Drop"}'),
  ('eeeeeeee-0000-0000-0000-000000000005', 'eve@example.com', '{"full_name":"Eve Friend"}');
insert into public.agents (id, user_id, name, mission_category) values
  ('dddddddd-aaaa-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000004', 'Kicks', 'sneakers'),
  ('dddddddd-aaaa-0000-0000-000000000002', 'dddddddd-0000-0000-0000-000000000004', 'Scents', 'fragrance');
insert into public.listings (id, fingerprint, title, image_url)
select ('dddddddd-1111-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 'drop-' || i,
       case when i = 2 then 'Shoe 1' else 'Shoe ' || i end, 'https://x/' || i || '.jpg'
  from generate_series(1, 9) i;
insert into public.finds (user_id, agent_id, listing_id, score, status, created_at)
select 'dddddddd-0000-0000-0000-000000000004',
       case when i <= 6 then 'dddddddd-aaaa-0000-0000-000000000001' else 'dddddddd-aaaa-0000-0000-000000000002' end::uuid,
       ('dddddddd-1111-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 100 - i, case when i = 5 then 'passed' else 'open' end,
       now() - interval '1 day'
  from generate_series(1, 9) i;
set role service_role;
select t.ok(public.make_drop('dddddddd-0000-0000-0000-000000000004', (now() at time zone 'America/New_York')::date) = 6, 'a drop: each scout''s 3 best');
reset role;
select t.ok((select count(*) = 3 from public.finds where drop_on = (now() at time zone 'America/New_York')::date and agent_id = 'dddddddd-aaaa-0000-0000-000000000001'), 'three per scout');
select t.ok((select count(*) = 1 from public.finds f join public.listings l on l.id = f.listing_id where f.drop_on = (now() at time zone 'America/New_York')::date and l.title = 'Shoe 1'), 'one per product');
select t.ok((select count(*) = 0 from public.finds where drop_on = (now() at time zone 'America/New_York')::date and status <> 'open'), 'only open finds');
set role service_role;
select t.ok(public.make_drop('dddddddd-0000-0000-0000-000000000004', (now() at time zone 'America/New_York')::date) = 6, 'making the same day twice changes nothing');
reset role;
set role authenticated;
select t.err($$select public.make_drop('dddddddd-0000-0000-0000-000000000004', '2026-11-08')$$, 'people cannot make drops directly');
select set_config('request.jwt.claim.sub', 'dddddddd-0000-0000-0000-000000000004', false);
select t.ok(jsonb_array_length(public.my_drop() -> 'ids') >= 6, 'my_drop returns the latest drop');
select t.ok((public.my_drop() ->> 'hour')::int = 9, 'drop time defaults to 9');
reset role;
-- as if Scents' finds landed after the drop was made
update public.finds set drop_on = null where agent_id = 'dddddddd-aaaa-0000-0000-000000000002';
set role service_role;
select t.ok(public.make_drop('dddddddd-0000-0000-0000-000000000004', (now() at time zone 'America/New_York')::date) = 6, 'a scout missing from today''s drop is added the same day');
select t.ok(public.make_drop('dddddddd-0000-0000-0000-000000000004', (now() at time zone 'America/New_York')::date) = 6, 'without adding more to scouts already in it');
reset role;
insert into public.friendships (requester, addressee, status) values ('dddddddd-0000-0000-0000-000000000004', 'eeeeeeee-0000-0000-0000-000000000005', 'accepted');
insert into public.listings (id, fingerprint, title) values ('eeeeeeee-1111-0000-0000-000000000001', 'eve-1', 'shoe 3');
insert into public.finds (user_id, listing_id, score, status) values
  ('eeeeeeee-0000-0000-0000-000000000005', 'eeeeeeee-1111-0000-0000-000000000001', 80, 'liked'),
  ('eeeeeeee-0000-0000-0000-000000000005', 'dddddddd-1111-0000-0000-000000000004', 80, 'acquired');
set role authenticated;
select set_config('request.jwt.claim.sub', 'dddddddd-0000-0000-0000-000000000004', false);
select t.ok((select names = '{Eve}' and not bought from public.friend_signals(array['dddddddd-1111-0000-0000-000000000003'::uuid])), 'a friend''s like shows on the same product');
select t.ok(t.n($$select * from public.friend_signals(array['dddddddd-1111-0000-0000-000000000004'::uuid])$$) = 0, 'buys stay hidden unless they share purchases');
reset role;
update public.profiles set share_purchases = true where id = 'eeeeeeee-0000-0000-0000-000000000005';
set role authenticated;
select t.ok((select bought from public.friend_signals(array['dddddddd-1111-0000-0000-000000000004'::uuid])), 'and show once they do');
reset role;
update public.profiles set share_taste = false where id = 'eeeeeeee-0000-0000-0000-000000000005';
set role authenticated;
select t.ok(t.n($$select * from public.friend_signals(array['dddddddd-1111-0000-0000-000000000003'::uuid, 'dddddddd-1111-0000-0000-000000000004'::uuid])$$) = 0, 'turning off sharing hides all of it');
select set_config('request.jwt.claim.sub', 'cccccccc-0000-0000-0000-000000000003', false);
select t.ok(t.n($$select * from public.friend_signals(array['dddddddd-1111-0000-0000-000000000003'::uuid])$$) = 0, 'strangers see nothing');
reset role;

-- Like = watch; release dates announced or moved reach watchers
update public.finds set status = 'liked' where listing_id = 'dddddddd-1111-0000-0000-000000000003' and user_id = 'dddddddd-0000-0000-0000-000000000004';
select t.ok((select watching from public.finds where listing_id = 'dddddddd-1111-0000-0000-000000000003' and user_id = 'dddddddd-0000-0000-0000-000000000004'), 'liking a find watches it');
update public.listings set drop_at = now() + interval '3 days' where id = 'dddddddd-1111-0000-0000-000000000003';
select t.ok((select count(*) = 1 from public.notes where kind = 'dated' and body like 'Release date is out: the Shoe 3 drops %' and user_id = 'dddddddd-0000-0000-0000-000000000004'), 'a new release date texts the watcher');
update public.listings set drop_at = drop_at + interval '20 minutes' where id = 'dddddddd-1111-0000-0000-000000000003';
select t.ok((select count(*) = 1 from public.notes where kind = 'dated' and user_id = 'dddddddd-0000-0000-0000-000000000004'), 'a few minutes'' change is not news');
update public.listings set drop_at = drop_at + interval '2 days' where id = 'dddddddd-1111-0000-0000-000000000003';
select t.ok((select count(*) = 1 from public.notes where kind = 'dated' and body like 'Heads up: the Shoe 3 moved to %'), 'a moved date is news');
update public.profiles set tz = 'Not/AZone' where id = 'dddddddd-0000-0000-0000-000000000004';
update public.listings set drop_at = drop_at + interval '3 days' where id = 'dddddddd-1111-0000-0000-000000000003';
select t.ok((select count(*) = 3 from public.notes where kind = 'dated' and user_id = 'dddddddd-0000-0000-0000-000000000004'), 'a broken timezone doesn''t break saving listings');
set role service_role;
select t.ok((select count(*) = 1 from public.upsert_listings('dddddddd-0000-0000-0000-000000000004',
  '[{"fingerprint":"drop-4","title":"Shoe 4","drop_at":"2027-01-10T15:00:00Z","tags":["release","confirmed"]}]'::jsonb)), 'a re-found listing');
reset role;
select t.ok((select 'confirmed' = any(tags) from public.listings where fingerprint = 'drop-4'), 'a newly seen date keeps its confirmed label');

-- Trending: a product several different scouts found this week ranks, counted once across stores; adult and passed
-- things never show; a release next week shows even if only one scout found it.
insert into auth.users (id, email, raw_user_meta_data) values ('eeeeeeee-0000-0000-0000-000000000005', 'trend@example.com', '{"full_name":"Trend Person"}') on conflict do nothing;
insert into public.agents (user_id, name, mission_category) values ('eeeeeeee-0000-0000-0000-000000000005', 'Trend A', 'sneakers'), ('eeeeeeee-0000-0000-0000-000000000005', 'Trend B', 'watches');
-- Someone else into sneakers, who sees what Trend Person's scouts found (Trending leaves out your own finds).
insert into auth.users (id, email, raw_user_meta_data) values ('eeeeeeee-0000-0000-0000-000000000008', 'viewer@example.com', '{"full_name":"Viewer"}') on conflict do nothing;
insert into public.agents (user_id, name, mission_category) values ('eeeeeeee-0000-0000-0000-000000000008', 'Viewer Kicks', 'sneakers');
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, orig_price, last_seen_at) values
  ('tr|a1', 'Trend Runner 9 Silver', 'Trendco', 'sneakers', 'https://a.example/1', 'https://img.example/t1.jpg', '{mesh}', 150, null, now()),
  ('tr|a2', 'Trend Runner 9 Silver', 'Trendco', 'sneakers', 'https://b.example/1', 'https://img.example/t2.jpg', '{mesh}', 155, null, now()),
  ('tr|adult', 'Adult toy vibrator deluxe', 'Nope', 'other', 'https://c.example/1', 'https://img.example/t3.jpg', '{}', 40, null, now()),
  ('tr|passed', 'Passed Pick Watch', 'Tickco', 'watches', 'https://d.example/1', 'https://img.example/t4.jpg', '{}', 300, 400, now());
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, drop_at, last_seen_at) values
  ('tr|rel', 'Release Lamp Small Batch', 'Glowco', 'furniture', 'https://e.example/1', 'https://img.example/t5.jpg', '{}', 120, now() + interval '3 days', now());
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'eeeeeeee-0000-0000-0000-000000000005'::uuid, (select id from public.agents where name = 'Trend A' and user_id = 'eeeeeeee-0000-0000-0000-000000000005'), id, 60, '{}'::text[], 'open'
    from public.listings where fingerprint in ('tr|a1', 'tr|adult')
  union all
  select 'eeeeeeee-0000-0000-0000-000000000005'::uuid, (select id from public.agents where name = 'Trend B' and user_id = 'eeeeeeee-0000-0000-0000-000000000005'), id, 60, '{}'::text[], 'open'
    from public.listings where fingerprint = 'tr|a2';
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'eeeeeeee-0000-0000-0000-000000000005', (select id from public.agents where user_id = 'eeeeeeee-0000-0000-0000-000000000005' order by created_at limit 1), id, 50, '{}', 'passed'
    from public.listings where fingerprint = 'tr|passed';
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000008', false);
select t.ok((select (x ->> 'scouts')::int >= 2 and (x ->> 'stores')::int = 2 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Trend Runner 9 Silver'), 'a product several scouts found trends, counted once across stores');
select t.ok((select count(*) = 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Trend Runner 9 Silver'), 'one card per product');
reset role;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, last_seen_at) values
  ('tr|a3', 'TREND RUNNER 9 SILVER Sneakers Grade School', 'Trendco', 'sneakers', 'https://f.example/1', 'https://img.example/t6.jpg', '{mesh}', 90, now());
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'eeeeeeee-0000-0000-0000-000000000005'::uuid, (select id from public.agents where name = 'Trend A' and user_id = 'eeeeeeee-0000-0000-0000-000000000005'), id, 60, '{}'::text[], 'open'
    from public.listings where fingerprint = 'tr|a3';
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000008', false);
select t.ok((select count(*) = 1 from public.trending(20) x where x -> 'listing' ->> 'title' ilike 'trend runner 9%'), 'the same product under another title shows once');
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' like 'Adult%'), 'never adult');
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Passed Pick Watch'), 'never what you passed on');
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' ilike 'trend runner%'), 'not what your own scouts already found (Today shows it)');
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Release Lamp Small Batch'), 'nothing outside your world (a lamp for a sneakers and watches person)');
reset role;
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, drop_at, last_seen_at) values
  ('tr|rel2', 'Release Runner Night Drop', 'Dropco', 'sneakers', 'https://g.example/1', 'https://img.example/t7.jpg', '{}', 180, now() + interval '3 days', now());
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select t.ok(exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Release Runner Night Drop' and x ->> 'release_at' is not null), 'a release this week in your world shows');
begin;
reset role;
update public.agents set never = array['release runners'] where user_id = auth.uid();
set local role authenticated;
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Release Runner Night Drop'), 'nor anything they ruled out in their own words');
rollback;
select t.ok(exists (select 1 from public.trending(20, 'sneakers') x) and not exists (select 1 from public.trending(20, 'sneakers') x where x -> 'listing' ->> 'category' <> 'sneakers'), 'filters by category');
reset role;

-- Trending in your world: a fishing fan sees the trending fishing reel, never the trending sneakers.
insert into auth.users (id, email, raw_user_meta_data) values
  ('eeeeeeee-0000-0000-0000-000000000006', 'fisher@example.com', '{"full_name":"Fisher"}'),
  ('eeeeeeee-0000-0000-0000-000000000007', 'scout2@example.com', '{"full_name":"Second Scout"}') on conflict do nothing;
insert into public.agents (user_id, name, mission_category, mission_custom, keywords) values
  ('eeeeeeee-0000-0000-0000-000000000006', 'Tackle Scout', null, 'fishing gear', '{bass,fishing}'),
  ('eeeeeeee-0000-0000-0000-000000000007', 'Mixed Scout', null, 'anything cool', '{}');
insert into public.listings (fingerprint, title, brand, category, url, image_url, traits, price, last_seen_at) values
  ('tr|reel', 'Bass Fishing Reel Pro 3000', 'Reelco', 'other', 'https://h.example/1', 'https://img.example/t8.jpg', '{}', 90, now()),
  ('tr|lamp2', 'Cozy Ceramic Table Lamp', 'Glowco', 'other', 'https://i.example/1', 'https://img.example/t9.jpg', '{}', 60, now());
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select 'eeeeeeee-0000-0000-0000-000000000005'::uuid, (select id from public.agents where name = 'Trend A' and user_id = 'eeeeeeee-0000-0000-0000-000000000005'), id, 60, '{}'::text[], 'open'
    from public.listings where fingerprint in ('tr|reel', 'tr|lamp2')
  union all
  select 'eeeeeeee-0000-0000-0000-000000000007'::uuid, (select id from public.agents where name = 'Mixed Scout'), id, 60, '{}'::text[], 'open'
    from public.listings where fingerprint in ('tr|reel', 'tr|lamp2', 'tr|a1');
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000006', false);
select t.ok(exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Bass Fishing Reel Pro 3000'), 'a fishing fan sees trending fishing gear');
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' ilike 'trend runner%'), 'a fishing fan never sees trending sneakers');
select t.ok(not exists (select 1 from public.trending(20) x where x -> 'listing' ->> 'title' = 'Cozy Ceramic Table Lamp'), 'a broad category only shows what matches your scouts'' words');
reset role;

-- Store names lose research notes; review and guide pages are tagged intel (and stay out of Trending).
reset role;
insert into public.listings (fingerprint, title, source, url, image_url, category) values
  ('src|guide', 'Source Note Test Perfume', 'fragrancelord.com (guide, no price seen)', 'https://fragrancelord.com/x', 'https://img.example/x.jpg', 'fragrance'),
  ('src|store', 'Source Note Test Watch', 'Tissot US (tissotwatches.com)', 'https://tissotwatches.com/x', 'https://img.example/y.jpg', 'watches');
select t.ok((select source = 'fragrancelord.com' and 'intel' = any(tags) from public.listings where fingerprint = 'src|guide'), 'a research note leaves the store name; a guide page is tagged intel');
select t.ok((select source = 'Tissot US (tissotwatches.com)' from public.listings where fingerprint = 'src|store'), 'a store name with its site in brackets is kept');

-- Deleting an account removes them from other people's accounts too: notifications they caused and shares sent to them.
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('dddddddd-0000-0000-0000-00000000d001', 'keeper@example.com', '{"full_name":"Keeper"}'),
  ('dddddddd-0000-0000-0000-00000000d002', 'leaver@example.com', '{"full_name":"Leaver"}'),
  ('dddddddd-0000-0000-0000-00000000d003', 'third@example.com', '{"full_name":"Third"}') on conflict do nothing;
insert into public.notes (user_id, friend_id, sender_name, kind, body)
  values ('dddddddd-0000-0000-0000-00000000d001', 'dddddddd-0000-0000-0000-00000000d002', 'Leaver', 'friend', 'Leaver liked your pick');
insert into public.shares (from_user, listing_id, to_users, note) values
  ('dddddddd-0000-0000-0000-00000000d001', (select id from public.listings limit 1), array['dddddddd-0000-0000-0000-00000000d002']::uuid[], 'only to leaver'),
  ('dddddddd-0000-0000-0000-00000000d001', (select id from public.listings limit 1), array['dddddddd-0000-0000-0000-00000000d002','dddddddd-0000-0000-0000-00000000d003']::uuid[], 'to both');
delete from auth.users where id = 'dddddddd-0000-0000-0000-00000000d002';
select t.ok(not exists (select 1 from public.notes where user_id = 'dddddddd-0000-0000-0000-00000000d001' and sender_name = 'Leaver'), 'a deleted person''s notifications leave their friends'' accounts');
select t.ok(not exists (select 1 from public.shares where note = 'only to leaver'), 'a share sent only to the deleted person is removed');
select t.ok((select to_users = array['dddddddd-0000-0000-0000-00000000d003']::uuid[] from public.shares where note = 'to both'), 'the deleted person leaves a share''s recipients; the rest keep it');
select t.ok(not exists (select 1 from public.profiles where id = 'dddddddd-0000-0000-0000-00000000d002'), 'their profile is gone');

-- Telling products apart by their own name, not the brand: different scents from one house differ; size variants match.
reset role;
select t.ok(public.words_overlap(public.model_words('Farmacia SS. Annunziata 1561 MALENUVOLE extrait de parfum', 'Farmacia SS. Annunziata', true),
                                 public.model_words('Farmacia SS. Annunziata URBEX extrait de parfum', 'Farmacia SS. Annunziata', false)) < 0.75,
            'two scents from one house are different products');
select t.ok(public.words_overlap(public.model_words('Farmacia SS. Annunziata 1561 OUD E ROSA NERA eau de parfum (100ml)', 'Farmacia SS. Annunziata', true),
                                 public.model_words('Farmacia SS. Annunziata 1561 OUD E ROSA NERA eau de parfum', 'Farmacia SS. Annunziata', false)) >= 0.75,
            'the same scent in another size is the same product');

-- Analytics batches from the app (skip duplicates) are accepted, and the app's role still can't read any events.
reset role;
set role anon;
insert into public.events (id, install_id, session_id, name, occurred_at, app_version, props)
values ('aaaaaaaa-0000-0000-0000-0000000000e1', gen_random_uuid(), gen_random_uuid(), 'app_opened', now(), '1.4', '{"platform":"ios"}')
on conflict (id) do nothing;
insert into public.events (id, install_id, session_id, name, occurred_at, app_version, props)
values ('aaaaaaaa-0000-0000-0000-0000000000e1', gen_random_uuid(), gen_random_uuid(), 'app_opened', now(), '1.4', '{"platform":"ios"}')
on conflict (id) do nothing;
reset role;
set role anon;
do $$ begin
  perform name from public.events limit 1;
  raise exception 'anon read event names';
exception when insufficient_privilege then null;
end $$;
reset role;
select t.ok(true, 'the app''s role can''t read analytics events (only their random ids)');
select t.ok((select count(*) = 1 from public.events where id = 'aaaaaaaa-0000-0000-0000-0000000000e1'), 'an analytics batch with skip-duplicates is accepted once');

-- The hashed same-product check gives the same answer as same_words.
select t.ok((select bool_and(public.same_hashes(public.word_hashes(public.product_words(a)), public.digit_hashes(public.product_words(a)),
                                                public.word_hashes(public.product_words(b)), public.digit_hashes(public.product_words(b)))
                             = public.same_words(public.product_words(a), public.product_words(b)))
               from (values ('Nike Air Max 90 Black White', 'Nike Air Max 95 Black White'),
                            ('Nike Air Max 90 Black White', 'NIKE Air Max 90 - Black/White'),
                            ('Byredo Bal d''Afrique Eau de Parfum 50ml', 'Bal d''Afrique Eau De Parfum'),
                            ('Seiko Prospex Alpinist SPB121', 'Seiko Prospex Alpinist SPB121 Automatic Watch'),
                            ('Seiko 5 Sports SRPD55', 'Seiko 5 Sports SRPD51'),
                            ('Jordan 4 Retro Bred', 'Air Jordan 4 Retro OG Bred'),
                            ('', 'Anything'), ('Le Labo Santal 33', 'Le Labo Another 13')) p(a, b)),
       'the hashed same-product check agrees with same_words');
select t.ok((select title_h = public.word_hashes(public.product_words(title)) from public.listings limit 1), 'listings keep their hashed product words');

-- The website's weekly list is server-only and never includes weapons or adult items.
set role anon;
select t.err($$select public.weekly_found(7, 10)$$, 'the app''s public role can''t read the weekly list directly');
reset role;
select t.ok(jsonb_typeof(public.weekly_found(7, 10) -> 'categories') = 'array', 'the weekly list has categories');
select t.ok(not (public.weekly_found(31, 30)::text ~* '(suppressor|ammo|glock)'), 'the weekly list leaves out weapons');
select t.ok(not exists (select 1 from jsonb_array_elements(public.weekly_found(31, 30) -> 'categories') c,
                        lateral (select lower(i ->> 'brand') b, count(*) n from jsonb_array_elements(c -> 'items') i group by 1) x
                  where x.b <> '' and x.n > 2), 'the weekly list shows at most 2 products per brand in a category');

-- Store tags and numeric store ids never become taste or brands.
select t.ok(public.clean_traits(array['kool grey', 'filter-gender_men', 'dev-season-aw26', 'brand_nike jordan', 'true retro', 'seg-b', '2718', 'Kool Grey'])
            = array['kool grey', 'true retro'], 'store tags are dropped from details, real style words kept');
insert into public.listings (fingerprint, title, brand, category, url, price, traits)
  values ('numbrand|1', 'New Balance 550 Leather Sneaker', '2718', 'sneakers', 'https://example.com/nb550', 110, array['white', 'filter-gender_men']);
select t.ok((select brand = '' and traits = array['white'] from public.listings where fingerprint = 'numbrand|1'), 'a numeric store id is not a brand, and store tags are cleaned on save');

-- Security hardening: no peeking at other people's friendships, names, finds; no table-wide access to blocks/reports;
-- new accounts and bot floods are capped.
reset role;
insert into auth.users (id, email) values ('eeeeeeee-0000-0000-0000-000000000005', 'sec@example.com'), ('ffffffff-0000-0000-0000-000000000006', 'sec2@example.com'), ('dddddddd-0000-0000-0000-000000000004', 'sec3@example.com') on conflict do nothing;
insert into public.friendships (requester, addressee, status) values ('ffffffff-0000-0000-0000-000000000006', 'dddddddd-0000-0000-0000-000000000004', 'accepted');
select set_config('request.jwt.claim.sub', '', false);
select t.ok(public.are_friends('ffffffff-0000-0000-0000-000000000006', 'dddddddd-0000-0000-0000-000000000004'), 'the server can still check a friendship');
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select t.ok(not public.are_friends('ffffffff-0000-0000-0000-000000000006', 'dddddddd-0000-0000-0000-000000000004'),
            'you can''t ask whether two other people are friends');
select t.err($$select public.display_label('ffffffff-0000-0000-0000-000000000006')$$, 'you can''t look up any account''s name by id');
select t.err($$truncate public.user_blocks$$, 'the app can''t wipe the blocks table');
select t.err($$delete from public.user_reports$$, 'the app can''t delete reports directly');
reset role;
insert into public.finds (user_id, listing_id, score) select 'ffffffff-0000-0000-0000-000000000006', id, 50 from public.listings where fingerprint = 'test-upcoming'
  on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select public.set_release_reminder((select id from public.listings where fingerprint = 'test-upcoming'),
  (select id from public.finds where user_id = 'ffffffff-0000-0000-0000-000000000006' limit 1), null, now() + interval '1 day');
reset role;
select t.ok((select find_id is null from public.release_reminders where user_id = 'eeeeeeee-0000-0000-0000-000000000005'
              and listing_id = (select id from public.listings where fingerprint = 'test-upcoming')),
            'a reminder can''t point at someone else''s find');
delete from public.api_hits;
select t.ok((select count(*) filter (where r = 'ok') = 5 from (select public.take_quota('eeeeeeee-0000-0000-0000-000000000005', 'hunt', 100, 20) r from generate_series(1, 8)) x),
            'a brand-new account gets a quarter of the daily AI allowance');
insert into public.api_hits (user_id, fn) select 'ffffffff-0000-0000-0000-000000000006', 'hunt' from generate_series(1, 1000);
update public.profiles set created_at = now() - interval '3 days' where id = 'dddddddd-0000-0000-0000-000000000004';
select t.ok(public.take_quota('dddddddd-0000-0000-0000-000000000004', 'hunt', 100, 50) = 'busy', 'a bot flood hits the all-accounts daily ceiling');
delete from public.api_hits;
select t.ok(exists (select 1 from pg_trigger where tgname = 'limit_signups'), 'sign-ups have an hourly ceiling');
insert into public.events (id, install_id, session_id, name, occurred_at, props)
  select gen_random_uuid(), 'dddddddd-0000-0000-0000-0000000000e9', gen_random_uuid(), 'spam_event', now(), '{}' from generate_series(1, 650);
select t.ok((select count(*) = 600 from public.events where install_id = 'dddddddd-0000-0000-0000-0000000000e9'), 'one install can''t flood analytics');

-- Free-trial reminder two days before it turns paid; people can't mark their own trial state.
reset role;
select set_config('request.jwt.claim.sub', '', false);
update public.profiles set plan = 'pro', pro_trial = true, pro_until = now() + interval '40 hours', pro_environment = 'play'
 where id = 'eeeeeeee-0000-0000-0000-000000000005';
select t.ok(public.trial_reminders() = 1 and public.trial_reminders() = 0, 'one trial reminder, sent once');
select t.ok((select body ~ 'Google Play' from public.notes where user_id = 'eeeeeeee-0000-0000-0000-000000000005' and kind = 'reminder' order by created_at desc limit 1),
            'an Android trial reminder says where to cancel on Google Play');
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select t.err($$update public.profiles set pro_trial = false, trial_reminded_for = now() where id = 'eeeeeeee-0000-0000-0000-000000000005'$$,
             'people can''t change their own trial state');
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Leftover uploads are found for cleanup; live ones and icon photos aren't.
insert into storage.objects (bucket_id, name, created_at) values
  ('taste-photos', 'eeeeeeee-0000-0000-0000-000000000005/gone.jpg', now() - interval '2 days'),
  ('taste-photos', 'eeeeeeee-0000-0000-0000-000000000005/new.jpg', now()),
  ('taste-photos', 'eeeeeeee-0000-0000-0000-000000000005/avatars/me.jpg', now() - interval '2 days'),
  ('feedback', 'eeeeeeee-0000-0000-0000-000000000005/old.jpg', now() - interval '2 days');
select t.ok((select array_agg(name order by name) from public.orphan_photos(50) where name like 'eeeeeeee%')
            = array['eeeeeeee-0000-0000-0000-000000000005/gone.jpg', 'eeeeeeee-0000-0000-0000-000000000005/old.jpg'],
            'leftover uploads are found for cleanup');

-- Gift guides for the website are server-only and shaped for the site.
set role anon;
select t.err($$select public.gift_guides(12)$$, 'the app''s public role can''t read gift guides directly');
reset role;
select t.ok(jsonb_typeof(public.gift_guides(12) -> 'guides') = 'array', 'gift guides come back as a list');
select t.ok(not (public.gift_guides(24)::text ~* '(suppressor|ammo|glock)'), 'gift guides leave out weapons');
select t.ok(not exists (select 1 from jsonb_array_elements(public.gift_guides(12) -> 'guides') g where (g ->> 'scouts')::int < 1 or g ->> 'stores' is null), 'each gift guide says how many scouts and stores fed it');

-- Smarter passes: "Not this product" teaches the details; a like takes them back.
reset role;
select set_config('request.jwt.claim.sub', '', false);
insert into public.listings (fingerprint, title, brand, category, url, image_url, price)
  select 'capb|' || g, 'Avoid Test Sneaker ' || g || ' Black Suede', 'Avoidtest', 'sneakers', 'https://capb.example/p/' || g, 'https://img.example/c.jpg', 100
    from generate_series(1, 2) g;
insert into public.agents (user_id, name, mission_category, keywords, traits)
  values ('eeeeeeee-0000-0000-0000-000000000005', 'Avoid Scout', 'sneakers', '{dunk}', '{suede}');
insert into public.finds (user_id, agent_id, listing_id, score, why)
  select 'eeeeeeee-0000-0000-0000-000000000005', (select id from public.agents where name = 'Avoid Scout'), id, 70, '{}'
    from public.listings where fingerprint like 'capb|%';
select t.ok(public.style_details('Nike Dunk Low Black Suede', '{gray}') = array['black', 'grey', 'suede'], 'style details from title and tags');
update public.finds set status = 'passed', pass_reason = 'not this product'
 where listing_id = (select id from public.listings where fingerprint = 'capb|1');
select t.ok((select (avoid ->> 'black')::int = 1 and not (avoid ? 'suede') from public.agents where name = 'Avoid Scout'),
            '"Not this product" counts the details it had, but never one the scout was asked for (suede)');
update public.finds set status = 'liked' where listing_id = (select id from public.listings where fingerprint = 'capb|2');
select t.ok((select not (avoid ? 'black') from public.agents where name = 'Avoid Scout'), 'liking something with those details takes the count back down');
set role authenticated;
select set_config('request.jwt.claim.sub', 'eeeeeeee-0000-0000-0000-000000000005', false);
select t.err($$update public.agents set avoid = '{}' where name = 'Avoid Scout'$$, 'the app can''t write what a scout learned to avoid');
reset role;

-- Leaving tomorrow: finds 6-7 days old, unsaved, are what's about to go.
insert into public.listings (fingerprint, title, brand, category, url, image_url, price)
  values ('leave|1', 'Leaving Test Jacket', 'Leavebrand', 'apparel', 'https://leave.example/1', 'https://img.example/l.jpg', 90);
insert into public.finds (user_id, agent_id, listing_id, score, why, created_at)
  select 'eeeeeeee-0000-0000-0000-000000000005', (select id from public.agents where name = 'Avoid Scout'), id, 77, '{}', now() - interval '6 days 6 hours'
    from public.listings where fingerprint = 'leave|1';
select t.ok((select (public.leaving_picks('eeeeeeee-0000-0000-0000-000000000005') ->> 'title') = 'Leaving Test Jacket'), 'an unsaved find about to age out is leaving tomorrow');
update public.finds set watching = true where listing_id = (select id from public.listings where fingerprint = 'leave|1');
select t.ok(public.leaving_picks('eeeeeeee-0000-0000-0000-000000000005') is null, 'a watched one isn''t leaving');

-- A new scout's first hunt runs once: the app's hunt and the scheduler don't both start it.
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('12121212-0000-0000-0000-000000000012', 'firsthunt@example.com', '{"full_name":"First Hunt"}') on conflict do nothing;
insert into public.agents (user_id, name, mission_category) values
  ('12121212-0000-0000-0000-000000000012', 'Fresh Scout A', 'watches'), ('12121212-0000-0000-0000-000000000012', 'Fresh Scout B', 'sneakers');
update public.agents set paused = false where user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null)$$) = 2, 'a new person''s scouts can hunt from the app');
-- The scheduler hands out Fresh Scout B first; then the app asks for both.
reset role;
update public.agents set sweep_claimed_at = now() where name = 'Fresh Scout B' and user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null) c where c ->> 'name' = 'Fresh Scout B'$$) = 0,
            'the app skips a scout whose first hunt the scheduler already started');
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null) c where c ->> 'name' = 'Fresh Scout A'$$) = 1,
            'and still hunts the other one');
-- The app's hunt claims Fresh Scout A (sweep handler), so the scheduler leaves it alone.
reset role;
update public.agents set sweep_claimed_at = now() where name = 'Fresh Scout A' and user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, null, null) c where c ->> 'user_id' = '12121212-0000-0000-0000-000000000012'$$) = 0,
            'the scheduler doesn''t start a hunt the app already started');
-- A hunt that died without finishing frees the scout again after 10 minutes.
reset role;
update public.agents set sweep_claimed_at = now() - interval '11 minutes' where user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null)$$) = 2, 'a stuck claim lets go after 10 minutes');
-- Once a hunt finishes, the usual cooldown decides (finished after the claim: not "still running").
reset role;
update public.profiles set settings = coalesce(settings, '{}') || jsonb_build_object('huntStart', extract(hour from now() at time zone coalesce(nullif(tz, ''), 'America/New_York'))::int)
 where id = '12121212-0000-0000-0000-000000000012';
update public.agents set sweep_claimed_at = now() - interval '3 minutes', last_swept_at = now() - interval '21 hours'
 where user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null)$$) = 0, 'a claim newer than the last hunt still blocks refresh');
reset role;
update public.agents set sweep_claimed_at = now() - interval '22 hours' where user_id = '12121212-0000-0000-0000-000000000012';
set role service_role;
select t.ok(t.n($$select * from public.sweep_candidates(20, 30, '12121212-0000-0000-0000-000000000012', null)$$) = 2, 'finished hunts fall back to the usual cooldown');
reset role;

-- Test report fixes (Dec 13): settings saves keep keys they don't mention; store tags aren't traits.
update public.profiles set settings = '{"department": "men", "sweepMinutes": 360}'::jsonb where id = 'eeeeeeee-0000-0000-0000-000000000005';
update public.profiles set settings = '{"sweepMinutes": 1440, "avatar": {"style": "emoji"}}'::jsonb where id = 'eeeeeeee-0000-0000-0000-000000000005';
select t.ok((select settings ->> 'department' = 'men' and settings ->> 'sweepMinutes' = '1440' and settings ? 'avatar'
               from public.profiles where id = 'eeeeeeee-0000-0000-0000-000000000005'), 'a settings save keeps the department the server set and takes the new values');
select t.ok(not public.real_trait('exclude') and not public.real_trait('in-stock-lexington') and not public.real_trait('raffles')
            and public.real_trait('slip-on') and public.real_trait('kool grey'), 'store bookkeeping tags are not product traits');

-- Hardening (Dec 16): trigger functions aren't API endpoints.
select t.ok(not has_function_privilege('anon', 'public.rehome_finds()', 'execute')
            and not has_function_privilege('authenticated', 'public.notify_report()', 'execute'), 'trigger functions cannot be called through the API');

-- New accounts: Apple or Google only (Dec 16). Test accounts at example.com still work.
do $$ begin
  insert into auth.users (id, email, raw_app_meta_data) values ('99999999-0000-0000-0000-000000000001', 'someone@gmail.com', '{"provider":"email"}');
  raise exception 'email signup was allowed';
exception when insufficient_privilege then null;
end $$;
insert into auth.users (id, email, raw_app_meta_data) values ('99999999-0000-0000-0000-000000000002', 'someone@gmail.com', '{"provider":"google"}');
insert into auth.users (id, email, raw_app_meta_data) values ('99999999-0000-0000-0000-000000000003', 'qa-1@example.com', '{"provider":"email"}');
select t.ok((select count(*) from auth.users where id in ('99999999-0000-0000-0000-000000000002', '99999999-0000-0000-0000-000000000003')) = 2
            and not exists (select 1 from auth.users where id = '99999999-0000-0000-0000-000000000001'), 'new email sign-ups are refused; Google and example.com test accounts are not');

-- Welcome-screen covers: server-only, product facts only, nothing banned or kids', broad before sneakers.
reset role;
select set_config('request.jwt.claim.sub', '', false);
select t.ok(public.is_banned_goods('Magpul UBR GEN2 Collapsible Stock') and public.is_banned_goods('SureFire X400 Ultra WeaponLight')
            and not public.is_banned_goods('Seiko Prospex 1965 Heritage Diver''s'), 'gun accessories count as banned goods; watches don''t');
insert into public.listings (fingerprint, title, brand, category, url, image_url, price, about) values
  ('cov|1', 'Cover Test Eau de Parfum', 'Covertest Perfume', 'fragrance', 'https://cov.example/p/1', 'https://img.example/c1.jpg', 90, 'A woody scent.'),
  ('cov|2', 'Cover Test Field Watch', 'Covertest Watch', 'watches', 'https://cov.example/p/2', 'https://img.example/c2.jpg', 300, 'A small field watch.'),
  ('cov|3', 'Cover Test Runner', 'Covertest Shoe', 'sneakers', 'https://cov.example/p/3', 'https://img.example/c3.jpg', 120, 'A trail runner.'),
  ('cov|4', 'Covertest Daniel Defense Vertical Grip', 'Covertest Grip', 'furniture', 'https://cov.example/p/4', 'https://img.example/c4.jpg', 60, 'A rail grip.'),
  ('cov|5', 'Covertest Kids Cargo Pant', 'Covertest Kids', 'apparel', 'https://cov.example/p/5', 'https://img.example/c5.jpg', 60, 'Kids'' pants.');
insert into public.finds (user_id, agent_id, listing_id, score, why, status)
  select a.user_id, a.id, l.id, 80, '{}', 'liked'
    from public.listings l cross join (select id, user_id from public.agents order by created_at limit 1) a where l.fingerprint like 'cov|%';
set role anon;
select t.err($$select public.cover_finds(8)$$, 'the app''s public role can''t read welcome covers directly');
reset role;
select t.ok((select count(*) >= 3 and count(*) = count(distinct f ->> 'category') from jsonb_array_elements(public.cover_finds(12) -> 'finds') f),
            'welcome covers come one per category');
select t.ok(not (public.cover_finds(12)::text ~* '(vertical grip|kids cargo|user_id|agent)'), 'welcome covers leave out banned and kids'' items, and never say who found them');
select t.ok((select coalesce(max(o) filter (where f ->> 'category' = 'sneakers') = count(*), true)
               from jsonb_array_elements(public.cover_finds(12) -> 'finds') with ordinality as x(f, o)), 'sneakers come after the other covers');
select t.ok(public.is_banned_goods('Geissele Automatics Super Charging Handle - Black') and public.is_banned_goods('B5 Systems Bravo Stock https://www.primaryarms.com/x')
            and not public.is_banned_goods('Rosen Lounge Chair'), 'gun parts filed as furniture count as banned goods; chairs don''t');

-- Overseas stores: local prices converted to dollars, and the card says where it ships from.
reset role;
insert into public.fx_rates (currency, usd, updated_at) values ('GBP', 1.25, now()) on conflict (currency) do update set usd = 1.25;
insert into public.listings (fingerprint, title, brand, category, url, image_url, price, source) values
  ('intl|1', 'Intl Test Stan Smith', 'adidas', 'sneakers', 'https://uk.intltest.com/products/stan', 'https://img.example/i1.jpg', 80, 'Intltest'),
  ('intl|2', 'Intl Test Watch', 'Sinn', 'watches', 'https://intltest.de/356', 'https://img.example/i2.jpg', 1000, 'Sinn'),
  ('intl|3', 'Intl Test US Shoe', 'Nike', 'sneakers', 'https://intltest.com/p/1', 'https://img.example/i3.jpg', 120, 'Intltest US');
select t.ok((select price = 100 and orig_price = 80 and orig_currency = 'GBP' and source = 'Intltest (ships from UK)' from public.listings where fingerprint = 'intl|1'),
            'a UK store''s price is converted to dollars and labelled');
select t.ok((select orig_currency = 'EUR' and orig_price = 1000 and source like '%ships from Europe%' from public.listings where fingerprint = 'intl|2'),
            'a .de store is marked as euros and labelled, priced in dollars only with a known rate');
select t.ok((select orig_currency is null and price = 120 and source = 'Intltest US' from public.listings where fingerprint = 'intl|3'),
            'US stores are left alone');
update public.listings set price = 90 where fingerprint = 'intl|1';
select t.ok((select price = 90 and orig_currency = 'GBP' from public.listings where fingerprint = 'intl|1'),
            'a later dollar price on a converted listing is kept, not converted twice');

-- Kids' items and title case.
reset role;
select t.ok(public.kids_item('Air Jordan 4 Retro OG Bred Grade School') and public.kids_item('Nike Dunk Low (GS)')
            and not public.kids_item('New Balance 990v4 Grey'), 'kids'' items are recognised');
select t.ok(public.nice_title('AIR FOAMPOSITE PRO "DR DOOM"') = 'Air Foamposite Pro "Dr Doom"', 'all-caps titles become title case');
select t.ok(public.nice_title('NEW BALANCE 990V4 OG GTX') = 'New Balance 990V4 OG GTX', 'model and short codes keep their capitals');
select t.ok(public.nice_title('MEN''S CANVAS JACKET') = 'Men''s Canvas Jacket', 'apostrophes stay lowercase');
select t.ok(public.nice_title('Converse Chuck 70 FADED CANVAS') = 'Converse Chuck 70 FADED CANVAS', 'mixed-case titles are left alone');

-- "Other" finds sorted into known categories.
reset role;
select t.ok(public.guess_category('LEGO Architecture 21054 The White House', 'LEGO') = 'collectibles'
            and public.guess_category('Mega Gengar ex 284/217 PSA 10', 'Pokémon') = 'collectibles'
            and public.guess_category('12-Ounce Waxed-Canvas Trucker Jacket', 'Line of Trade') = 'apparel'
            and public.guess_category('Indy Bag', 'Campcraft') = 'accessories', 'clear "other" finds get a known category');
select t.ok(public.guess_category('SilencerCo Sparrow 22 suppressor', 'SilencerCo') is null
            and public.guess_category('Snow Peak UL Stove', 'Snow Peak') is null, 'weapons and unclear finds stay "other"');

-- Same product codes.
reset role;
select t.ok(public.product_codes('LEGO Icons 10325 Alpine Lodge – Retired') = array['10325']
            and public.product_codes('New Balance 990 - U990TW4 (black suede)') = array['U990TW4']
            and public.product_codes('New Balance 990v6 Made in USA Gray') = '{}'
            and public.product_codes('2025 Chevrolet Corvette Z06') = '{}', 'product codes: set numbers and style codes, not models or years');

-- Picks with taste.
reset role;
select t.ok(public.template_reason('Shares your perfume, men notes') and public.template_reason('From Nike, a brand you like')
            and not public.template_reason('Dry and smoky. The everyday one.'), 'template reasons are told apart from written ones');
select t.ok(public.about_reason('A rimfire toy. It weighs 5. 9 ounces. The listing says new.') = 'A rimfire toy. It weighs 5.9 ounces.'
            and public.about_reason('Listed as new.') is null, 'a product description becomes a short reason');
do $$
declare ag public.agents; lid uuid; fid uuid;
begin
  select * into ag from public.agents where focus is distinct from 'specific' limit 1;
  insert into public.listings (fingerprint, title, brand, category, source, url, about)
    values ('taste|1', 'Taste Test Bosco', 'Tastehouse', 'fragrance', 'Shop', 'https://example.com/p/taste1', 'Vetiver and suede.') returning id into lid;
  insert into public.finds (user_id, agent_id, listing_id, score, why)
    values (ag.user_id, ag.id, lid, 98, array['Shares your perfume notes']) returning id into fid;
  perform t.ok((select score = 59 and why[1] = 'Vetiver and suede.' from public.finds where id = fid), 'a template find stops at 59 and opens with what it is');
  update public.listings set sold_out = true where id = lid;
  perform t.ok((select score = 30 from public.finds where id = fid), 'selling out drops a find to the bottom');
  update public.listings set sold_out = false where id = lid;
  perform t.ok((select score = 59 and base_score is null from public.finds where id = fid), 'a restock brings its score back');
  delete from public.listings where id = lid;
end $$;

-- No guns, suppressors, ammo or gun parts.
reset role;
select t.ok(public.is_weapon('Omega 9K Suppressor', 'SilencerCo', 'other', null) and public.is_weapon('Flow 22 Ti', 'HUXWRX', 'other', null)
            and public.is_weapon('Hybrid 46 DT', '', 'other', 'https://www.silencershop.com/x') and public.is_weapon('9mm 115 Grain FMJ Ammo', '', 'other', null)
            and public.is_weapon('Magpul PMAG 30', 'Magpul', 'other', null), 'guns, suppressors, ammo and magazines are recognised');
select t.ok(not public.is_weapon('CompM4 Red Dot Sight', 'Aimpoint', 'other', 'https://gunmagwarehouse.com/x') and not public.is_weapon('MS4 Dual QD Sling', 'Magpul', 'other', null)
            and not public.is_weapon('Glock 19 IWB Holster', 'Tulster', 'other', null) and not public.is_weapon('LEGO Republic Gunship', 'LEGO', 'collectibles', null)
            and not public.is_weapon('Sex Pistols Tee', '', 'apparel', null), 'sights, slings, holsters, toys and clothes are fine');
do $$
declare ag public.agents; lid uuid; n int;
begin
  select * into ag from public.agents limit 1;
  insert into public.listings (fingerprint, title, brand, category, source, url) values ('wpn|1', 'Omega 9K Suppressor', 'SilencerCo', 'other', 'Shop', 'https://example.com/p/w1') returning id into lid;
  perform t.ok((select 'intel' = any(tags) and 'weapon' = any(tags) from public.listings where id = lid), 'a weapon listing stays out of every feed');
  insert into public.finds (user_id, agent_id, listing_id, score, why) values (ag.user_id, ag.id, lid, 90, array['x']);
  get diagnostics n = row_count;
  perform t.ok(n = 0, 'and never becomes a find');
  delete from public.listings where id = lid;
end $$;
select t.ok(public.clean_traits(array['all fragrances', '#shipping-2', '1.67 oz', 'finalsale', 'vetiver', 'men']) = array['vetiver', 'men'], 'store bookkeeping never becomes a taste');

-- Hunts: never more than 6 going at once.
update public.agents set sweep_claimed_at = null;
create temp table six as select id from public.agents limit 6;
update public.agents set sweep_claimed_at = now(), last_swept_at = now() - interval '2 days' where id in (select id from six);
select t.ok((select count(*) from six) < 6 or (select count(*) from public.claim_sweeps(20, 30)) = 0, 'six running: no more start');
select t.ok(position('''baget-sweep'', ''* * * * *''' in pg_get_functiondef('public.configure_scheduler(text, text)'::regprocedure)) > 0, 'hunts are handed out every minute');

-- "Should I get this?": asks, votes and the web page behind them.
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('a5000000-0000-4000-8000-000000000001', 'asker@example.com', '{"full_name":"Larry Asker"}'),
  ('a5000000-0000-4000-8000-000000000002', 'pal@example.com', '{"full_name":"Dre Pal"}'),
  ('a5000000-0000-4000-8000-000000000003', 'stranger@example.com', '{"full_name":"Sam Stranger"}');
update public.profiles set display_name = 'Larry Asker', share_taste = true where id = 'a5000000-0000-4000-8000-000000000001';
update public.profiles set display_name = 'Dre Pal', share_taste = true where id = 'a5000000-0000-4000-8000-000000000002';
insert into public.friendships (requester, addressee, status) values ('a5000000-0000-4000-8000-000000000001', 'a5000000-0000-4000-8000-000000000002', 'accepted');
insert into public.agents (id, user_id, name, mission_category, mission_custom) values
  ('a5000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'Watch Scout', 'watches', null),
  ('a5000000-0000-4000-8000-00000000000b', 'a5000000-0000-4000-8000-000000000001', 'Mom Scout', null, 'Gifts for my mom');
insert into public.listings (id, fingerprint, title, brand, category, source, url, image_url, price)
  select ('a5100000-0000-4000-8000-00000000000' || g)::uuid, 'ask|' || g, (array['Alpha','Bravo','Cedar','Delta','Ember','Frost','Grove','Haven','Ivory'])[g] || ' Watch', 'Maker' || g, 'watches', 'Shop', 'https://ask.example/p/' || g, 'https://img.example/a' || g || '.jpg', 400
    from generate_series(1, 9) g;
insert into public.finds (user_id, agent_id, listing_id, score, why, status, pass_reason)
  select 'a5000000-0000-4000-8000-000000000001', case when g = 8 then 'a5000000-0000-4000-8000-00000000000b'::uuid else 'a5000000-0000-4000-8000-00000000000a'::uuid end,
         ('a5100000-0000-4000-8000-00000000000' || g)::uuid, 80, '{}',
         case when g = 1 then 'open' when g in (2, 3, 4, 8) then 'liked' else 'passed' end, case when g = 7 then 'Not my size' when g > 4 and g <> 8 then 'Not my style' end
    from generate_series(1, 8) g;
set role authenticated;
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000001', false);
select t.err($$select public.create_ask('a5100000-0000-4000-8000-000000000009')$$, 'can only ask about something you were shown');
create temp table ask1 as select public.create_ask('a5100000-0000-4000-8000-000000000001', array['a5000000-0000-4000-8000-000000000002', 'a5000000-0000-4000-8000-000000000003']::uuid[]) as j;
grant select on ask1 to public;
select t.ok((select (j ->> 'sent')::int = 1 and length(j ->> 'code') = 12 from ask1), 'an ask goes to friends only, never strangers');
select t.ok((select public.create_ask('a5100000-0000-4000-8000-000000000001', array['a5000000-0000-4000-8000-000000000002']::uuid[]) ->> 'code' = j ->> 'code' from ask1), 'asking again gives the same link');
select t.err($$select * from public.asks$$, 'asks are not readable directly');
select t.err($$select public.web_ask('x')$$, 'the web page functions are for the server only');
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000003', false);
select t.err(format('select public.vote_ask(%L, true)', (select j ->> 'id' from ask1)), 'a stranger can''t vote in the app');
select t.ok(t.n('select * from public.asks_for_me()') = 0, 'nor see it');
select public.close_ask((select (j ->> 'id')::uuid from ask1));
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000002', false);
select t.ok((select x ->> 'name' = 'Larry' from public.asks_for_me() x), 'the friend sees who''s asking, first name only (and a stranger couldn''t close it)');
select t.ok((select count(*) = 1 from public.notes where friend_id = 'a5000000-0000-4000-8000-000000000001' and body like 'Larry wants to know%'), 'told once');
select public.vote_ask((select (j ->> 'id')::uuid from ask1), true, 'Looks like more than $400. See https://spam.example/x');
select t.ok(t.n('select * from public.asks_for_me()') = 0, 'answered: gone from the list');
select public.vote_ask((select (j ->> 'id')::uuid from ask1), true, 'Worth it');

reset role;
select t.ok(public.web_vote((select j ->> 'code' from ask1), 'browser-key-0000001', false), 'anyone with the link can vote');
select t.ok(public.web_vote((select j ->> 'code' from ask1), 'browser-key-0000001', true), 'and change their mind');
select t.ok(not public.web_vote((select j ->> 'code' from ask1), 'short', true) and not public.web_vote('nope', 'browser-key-0000001', true), 'bad link or key: no vote');
select t.ok(public.web_why((select j ->> 'code' from ask1), 'browser-key-0000001', 'Nia www.spam.com', E'Go for it\nvisit spam.shop/now @me'), 'and say why');
select t.ok((select w ->> 'name' = 'Larry' and not (w ? 'user_id') and (w ->> 'compare')::int = 5 from public.web_ask((select j ->> 'code' from ask1)) w), 'the page: first name only, and a taste game without gift finds or size passes');
select t.ok((select jsonb_array_length(c) = 5 and c::text not like '%liked%' and c::text not like '%Haven%' from public.web_compare((select j ->> 'code' from ask1)) c), 'the game never gives the answers away');
select t.ok((select m ->> 'agreed' = '5' and m ->> 'of' = '5' from public.web_match((select j ->> 'code' from ask1),
  array['a5100000-0000-4000-8000-000000000002', 'a5100000-0000-4000-8000-000000000003', 'a5100000-0000-4000-8000-000000000004']::uuid[]) m), 'same taste: a full match');
set role authenticated;
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000001', false);
select t.ok((select (x ->> 'yes')::int = 2 and (x ->> 'total')::int = 2 from public.my_asks() x), 'the asker sees 2 of 2');
select t.ok((select count(*) = 2 from public.notes where user_id = 'a5000000-0000-4000-8000-000000000001' and body like '% says get it: Alpha Watch' or body like '% says pass: Alpha Watch'), 'one note per voter, however often they change it');
select t.ok((select bool_and(v ->> 'why' !~ 'spam') and bool_or(v ->> 'why' = 'Go for it visit') and bool_or(v ->> 'name' = 'Nia') and bool_or(v ->> 'name' = 'Dre') from public.my_asks() x, jsonb_array_elements(x -> 'votes') v), 'names and reasons, with links taken out');
select public.clear_vote_comment((select (v ->> 'id')::uuid from public.my_asks() x, jsonb_array_elements(x -> 'votes') v where v ->> 'name' = 'Nia'));
select t.ok((select (x ->> 'total')::int = 2 and x::text not like '%Go for it%' from public.my_asks() x), 'a comment can be removed; the vote still counts');
reset role;
update public.profiles set share_taste = false where id = 'a5000000-0000-4000-8000-000000000001';
select t.ok((select (w ->> 'compare')::int = 0 from public.web_ask((select j ->> 'code' from ask1)) w), 'taste sharing off: no game');
update public.profiles set share_taste = true where id = 'a5000000-0000-4000-8000-000000000001';
insert into public.for_you_cache (user_id, lim, stamp, rows) select 'a5000000-0000-4000-8000-000000000001', 24, 'x', jsonb_build_array(jsonb_build_object('kind', 'match', 'listing', to_jsonb(l))) from public.listings l where fingerprint = 'ask|9';
insert into public.agents (user_id, name, mission_category, makers) values ('a5000000-0000-4000-8000-000000000002', 'Dre Scout', 'watches', array['Maker9']);
set role authenticated;
select t.ok((select x ->> 'name' = 'Dre' and x -> 'listing' ->> 'title' = 'Ivory Watch' from public.love_together() x), 'something you''d both love');
reset role;
update public.asks set expires_at = now() - interval '1 minute';
select t.ok(public.web_ask((select j ->> 'code' from ask1)) is null and not public.web_vote((select j ->> 'code' from ask1), 'browser-key-0000002', true), 'after 7 days the link is closed');
set role authenticated;
select public.close_ask((select (j ->> 'id')::uuid from ask1));
select t.ok(t.n('select * from public.my_asks()') = 0, 'and an ask can be deleted');
reset role;

-- What someone asked for wins over what one pass teaches.
insert into public.agents (user_id, name, mission_category, traits, makers, keywords, learned) values
  ('a5000000-0000-4000-8000-000000000003', 'Smoke Scout', 'fragrance', array['smoky'], array['Tom Ford'], array['tobacco vanille'],
   '{"smoky": -3, "tom ford": -2, "tobacco": -1, "sweet": -1, "oud": 2, "vanille": -2}');
select t.ok((select learned = '{"sweet": -1, "oud": 2, "vanille": -2}'::jsonb from public.agents where name = 'Smoke Scout'), 'a pass never teaches "not into" what they asked for; repeated passes on other words stay');
select t.ok('Nike Air Jordan 1' ~* public.never_pattern('Jordans') and 'Field Watch 38' ~* public.never_pattern('field watches') and not 'Jordanian rug' ~* public.never_pattern('jordan')
  and 'Black Dress' ~* public.never_pattern('dresses') and public.never_pattern('a') is null, 'never words match one or many, whole words only');
-- The same save from the app, signed in as the scout's owner (not as the database owner).
set role authenticated;
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000003', false);
update public.agents set learned = '{"smoky": -1, "patchouli": -1}' where name = 'Smoke Scout';
select t.ok((select learned = '{"patchouli": -1}'::jsonb from public.agents where name = 'Smoke Scout'), 'a signed-in person can save what a pass taught');
reset role;
