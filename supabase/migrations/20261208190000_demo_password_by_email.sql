-- The App Review account was recreated under a new id (Nov 30), so resetting its password by the old fixed id did
-- nothing. The reset now finds the account by its email (the one listed for App Review).
drop function if exists public.set_demo_password(text);
create or replace function public.set_demo_password(p_hash text, p_email text default 'appreview@example.com')
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if p_hash !~ '^\$2[aby]\$\d\d\$[./A-Za-z0-9]{53}$' then raise exception 'bcrypt hash required'; end if;
  update auth.users set encrypted_password = p_hash, updated_at = now() where lower(email) = lower(p_email);
  return found;
end $$;
revoke all on function public.set_demo_password(text, text) from public, anon, authenticated;
grant execute on function public.set_demo_password(text, text) to service_role;
