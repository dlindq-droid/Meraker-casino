-- Permit competition stake rows up to 1000 coins. Existing bets are unchanged.
alter table public.competition_bets
  drop constraint if exists competition_bets_stake_check;
alter table public.competition_bets
  add constraint competition_bets_stake_check
  check (stake between 1 and 1000);

-- Admin-configured per-player stake limits may be set up to 1000.
create or replace function public.admin_set_competition_max_stake(
  p_event_key text,
  p_max_stake integer
)
returns void
language plpgsql
security definer
set search_path=public
as $$
declare
  v_status text;
  v_highest_used integer;
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;
  if p_max_stake is null or p_max_stake<1 or p_max_stake>1000 then
    raise exception 'Maksinnsatsen må være mellom 1 og 1000 mynter';
  end if;

  select status into v_status
    from public.competitions
    where event_key=p_event_key
    for update;
  if v_status is null or v_status='settled' then
    raise exception 'Oppgaven finnes ikke, eller er allerede gjort opp';
  end if;

  select coalesce(max(used),0)::integer into v_highest_used
    from (
      select sum(stake)::integer as used
      from public.competition_bets
      where event_key=p_event_key
      group by player_id
    ) totals;
  if p_max_stake<v_highest_used then
    raise exception 'Maksinnsatsen kan ikke settes lavere enn det noen allerede har satset (% mynter)',v_highest_used;
  end if;

  update public.competitions
    set max_stake=p_max_stake
    where event_key=p_event_key;
end;
$$;

revoke all on function public.admin_set_competition_max_stake(text,integer) from public,anon,authenticated;
grant execute on function public.admin_set_competition_max_stake(text,integer) to authenticated;
