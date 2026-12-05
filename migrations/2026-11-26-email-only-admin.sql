-- For this private, low-stakes event, allow administrators to enter by email
-- address alone. This is intentionally identity-only, not mailbox verification.
create or replace function public.login_admin_by_email(p_email text)
returns boolean
language plpgsql
security definer
set search_path=public
as $$
declare
  v_player uuid;
begin
  if auth.uid() is null
     or coalesce(auth.jwt()->>'is_anonymous','false')<>'true'
     or coalesce(trim(p_email),'')='' then
    return false;
  end if;

  select p.id into v_player
    from public.players p
    where p.role='admin' and lower(p.email)=lower(trim(p_email))
    for update;

  if v_player is null then return false; end if;

  update public.players set user_id=auth.uid() where id=v_player;
  return found;
end $$;

revoke all on function public.login_admin_by_email(text) from public,anon;
grant execute on function public.login_admin_by_email(text) to authenticated;
