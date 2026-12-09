-- Free-trial reminder: two days before a Baget Pro trial turns into a paid plan, the person gets a notification that says
-- when it ends and how to cancel. The subscription function marks trials when Apple or Google Play confirms one.
alter table public.profiles add column if not exists pro_trial boolean not null default false;
alter table public.profiles add column if not exists trial_reminded_for timestamptz;

create or replace function public.trial_reminders() returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in
    select id, pro_until, coalesce(pro_environment, '') like 'play%' as android from public.profiles
     where pro_trial and plan = 'pro'
       and pro_until between now() + interval '24 hours' and now() + interval '48 hours'
       and trial_reminded_for is distinct from pro_until
     limit 200
  loop
    insert into public.notes (user_id, sender_name, kind, body)
    values (r.id, 'Baget', 'reminder',
            'Your free Baget Pro trial ends in about 2 days, and then your plan starts. To keep Pro you don''t need to do anything. To cancel, go to '
            || case when r.android then 'Google Play → Payments & subscriptions' else 'Settings → your name → Subscriptions' end
            || '. If you already canceled, you''re all set.');
    update public.profiles set trial_reminded_for = r.pro_until where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.trial_reminders() from public, anon, authenticated;
grant execute on function public.trial_reminders() to service_role;

-- Uploads left behind: taste photos whose scout or photo was deleted, and feedback screenshots whose feedback is gone.
-- The daily upkeep deletes these files from storage (a day after, so an upload in progress is never caught).
create or replace function public.orphan_photos(p_limit int default 200)
returns table (bucket text, name text) language sql stable security definer set search_path = public, storage as $$
  select o.bucket_id, o.name from storage.objects o
   where o.created_at < now() - interval '1 day'
     and ((o.bucket_id = 'taste-photos' and (storage.foldername(o.name))[2] is distinct from 'avatars'
           and not exists (select 1 from public.taste_photos t where t.storage_path = o.name))
       or (o.bucket_id = 'feedback' and not exists (select 1 from public.feedback f where f.photo_path = o.name)))
   limit greatest(1, least(coalesce(p_limit, 200), 500))
$$;
revoke all on function public.orphan_photos(int) from public, anon, authenticated;
grant execute on function public.orphan_photos(int) to service_role;
