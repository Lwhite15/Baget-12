-- From the "20 ways someone hacks your vibecoded app" check (Dec 16):
--  * Trigger functions are never meant to be called as API endpoints: take EXECUTE away from the app roles
--    (Postgres still runs them as triggers).
--  * Pin search_path on helper and trigger functions so a function can't pick up an object from another schema.

do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname in ('check_worn_ring', 'follow_drop_date', 'listing_date_changed',
           'no_blocked_contact', 'note_activity_day', 'notify_report', 'pass_twins', 'rehome_finds')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
  end loop;

  for f in
    select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname in ('host_of', 'same_hashes', 'words_overlap', 'brand_key', 'wrong_dept',
           'keep_server_settings', 'feature_label', 'mmdd_on', 'next_birthday', 'is_adult', 'is_adult_host',
           'agents_no_adult', 'finds_no_adult', 'finds_like_watches', 'safe_tz', 'merge_profile_settings',
           'clean_listing_source', 'clean_traits', 'clean_listing_details', 'clean_agent_traits', 'real_trait')
  loop
    execute format('alter function %s set search_path = public, pg_temp', f.sig);
  end loop;
end $$;
