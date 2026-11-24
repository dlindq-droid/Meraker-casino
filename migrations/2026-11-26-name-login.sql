-- Allow participants to claim their account by selecting their name only.
-- Keep the first-device binding: an already claimed player must be reset by
-- an administrator before moving to another device.
create or replace function public.login_player_by_name(p_display_name text)
returns boolean
language plpgsql
security definer
set search_path=public
as $$
declare
  v_player uuid;
  v_bound_user uuid;
begin
  if auth.uid() is null
     or coalesce(auth.jwt()->>'is_anonymous','false')<>'true'
     or coalesce(trim(p_display_name),'')='' then
    return false;
  end if;

  select p.id,p.user_id into v_player,v_bound_user
    from public.players p
    where p.role='player' and p.display_name=trim(p_display_name)
    for update;

  if v_player is null then return false; end if;
  if v_bound_user is not null and v_bound_user<>auth.uid() then return false; end if;

  update public.players set user_id=auth.uid() where id=v_player;
  return found;
end $$;

revoke all on function public.login_player_by_name(text) from public,anon;
grant execute on function public.login_player_by_name(text) to authenticated;
