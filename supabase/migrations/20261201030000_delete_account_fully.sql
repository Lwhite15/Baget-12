-- Deleting an account removes every trace of that person, including what sits in other people's accounts:
-- notifications they caused ("Maya liked your pick", with their name) and their id in shares sent to them.
-- (Their own scouts, finds, photos, friendships, shares and replies were already removed by the cascade.)

-- Notifications about a deleted person go with them, instead of staying behind with their name and no link.
alter table public.notes drop constraint if exists notes_friend_id_fkey;
alter table public.notes add constraint notes_friend_id_fkey
  foreign key (friend_id) references public.profiles (id) on delete cascade;
delete from public.notes where friend_id is null and kind = 'friend';

-- Shares they received: their id leaves the recipient list; a share left with nobody to send to is removed.
create or replace function public.forget_deleted_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.shares where to_users = array[old.id];
  update public.shares set to_users = array_remove(to_users, old.id) where old.id = any(to_users);
  return old;
end $$;
revoke all on function public.forget_deleted_profile() from public, anon, authenticated;

drop trigger if exists profiles_forget_deleted on public.profiles;
create trigger profiles_forget_deleted before delete on public.profiles
  for each row execute function public.forget_deleted_profile();
