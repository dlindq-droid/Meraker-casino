-- Give the two administrators a reliable, private list of every participant's
-- mission. Participants continue to use my_secret_mission() for their own row.
create or replace function public.admin_list_secret_missions()
returns table(
  player_id uuid,
  mission_text text,
  completed boolean,
  award_coins integer,
  awarded_at timestamptz
)
language plpgsql
stable
security definer
set search_path=public
as $$
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;

  return query
    select m.player_id,m.mission_text,m.completed,m.award_coins,m.awarded_at
    from public.secret_missions m
    join public.players p on p.id=m.player_id
    where p.role='player'
    order by p.display_name;
end;
$$;

revoke all on function public.admin_list_secret_missions() from public,anon;
grant execute on function public.admin_list_secret_missions() to authenticated;
