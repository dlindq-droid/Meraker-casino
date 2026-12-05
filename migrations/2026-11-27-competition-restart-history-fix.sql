-- Remove ledger history left behind by individual/team betting resets made
-- before competition_event_key was used. For already reopened events, keep
-- ledger entries created with the current run's remaining bets.
begin;

delete from public.ledger l
using public.competitions c
where l.competition_event_key=c.event_key
  and c.kind in ('individual','team')
  and c.status in ('draft','open','closed')
  and (
    c.status='draft'
    or not exists (
      select 1 from public.competition_bets b where b.event_key=c.event_key
    )
    or l.created_at < (
      select min(b.created_at)
      from public.competition_bets b
      where b.event_key=c.event_key
    )
  );

-- A reset event is a clean slate. Clear any leftover event history atomically
-- as it is opened again, before players can place bets in the new run.
create or replace function public.admin_set_competition_state(p_event_key text,p_open boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype; v_player_members integer; v_players integer;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null then raise exception 'Ukjent oppgave'; end if;
  if p_open then
    if v_comp.status<>'draft' then raise exception 'Betting kan bare åpnes én gang'; end if;
    if v_comp.kind in ('individual','team','roulette') then
      if not exists(select 1 from public.competition_outcomes where event_key=p_event_key) or
         exists(select 1 from public.competition_outcomes where event_key=p_event_key and odds is null) then
        raise exception 'Legg inn odds for alle utfall før åpning';
      end if;
      if trim(v_comp.description)='' then raise exception 'Legg inn oppgaveteksten før åpning'; end if;
    end if;
    if v_comp.kind='team' then
      select count(*) into v_player_members from public.competition_team_members m join public.players p on p.id=m.player_id where m.event_key=p_event_key and p.role='player';
      select count(*) into v_players from public.players where role='player';
      if v_player_members<>v_players then raise exception 'Sett alle deltakerne på et lag før åpning'; end if;
    end if;
    if v_comp.kind in ('individual','team') then
      delete from public.ledger where competition_event_key=p_event_key;
    end if;
    update public.competitions set status='open' where event_key=p_event_key;
  else
    if v_comp.status<>'open' then raise exception 'Bettingen er ikke åpen'; end if;
    update public.competitions set status='closed' where event_key=p_event_key;
  end if;
end $$;

revoke all on function public.admin_set_competition_state(text,boolean) from public,anon;
grant execute on function public.admin_set_competition_state(text,boolean) to authenticated;

commit;
