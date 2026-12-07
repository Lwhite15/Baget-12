-- Analytics were never recorded: the apps send batches with "skip duplicates" (INSERT ... ON CONFLICT (id) DO NOTHING),
-- which needs the app's role to be able to see the id column, and it couldn't, so every batch came back 401 (and a
-- resent batch would also fail forever on the conflict).
-- The app's role may now read the id column only: ids are random and say nothing; every other column (event names,
-- install ids, props) stays unreadable.
grant select (id) on public.events to anon;
drop policy if exists "app sees event ids for duplicates" on public.events;
create policy "app sees event ids for duplicates" on public.events for select to anon using (true);
