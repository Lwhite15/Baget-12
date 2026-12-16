-- New accounts sign up with Apple or Google only (Larry, Dec 16). Email-and-password sign-ups were activated without
-- proving the person owns the address, which allows account pre-hijacking (sign up first with someone else's email,
-- then share the account once they sign in with Google), plus credential stuffing and email enumeration.
-- Existing email accounts (and App Review's demo login) keep signing in; only new email sign-ups are refused.
-- Addresses at example.com stay allowed: QA and the daily reel make throwaway test accounts there, and no real person
-- can own one.

create or replace function public.no_email_signups() returns trigger language plpgsql
set search_path = public, pg_temp as $$
begin
  if new.raw_app_meta_data ->> 'provider' = 'email'   -- Supabase Auth always records how the account signed up
     and lower(coalesce(new.email, '')) !~ '@example\.com$' then
    raise exception 'Create your Baget account with Apple or Google.' using errcode = '42501';
  end if;
  return new;
end $$;
revoke execute on function public.no_email_signups() from public, anon, authenticated;

drop trigger if exists no_email_signups on auth.users;
create trigger no_email_signups before insert on auth.users
  for each row execute function public.no_email_signups();
