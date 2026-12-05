-- Allow a subset of participants to take part in team competitions.
-- Keep the existing closed-betting reopen behavior intact.
create or replace function public.admin_set_competition_state(p_event_key text,p_open boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null then raise exception 'Ukjent oppgave'; end if;

  if p_open then
    if v_comp.status not in ('draft','closed') then
      raise exception 'Bettingen kan bare åpnes fra utkast eller når den er stengt';
    end if;
    if v_comp.status='closed' and exists(select 1 from public.competition_results where event_key=p_event_key) then
      raise exception 'Et oppgjør med registrert resultat kan ikke åpnes igjen';
    end if;
    if v_comp.kind in ('individual','team','roulette') then
      if not exists(select 1 from public.competition_outcomes where event_key=p_event_key) or
         exists(select 1 from public.competition_outcomes where event_key=p_event_key and odds is null) then
        raise exception 'Legg inn odds for alle utfall før åpning';
      end if;
      if trim(v_comp.description)='' then raise exception 'Legg inn oppgaveteksten før åpning'; end if;
    end if;
    if v_comp.kind='team' and exists(
      select 1
      from public.competition_outcomes o
      where o.event_key=p_event_key
        and not exists(
          select 1
          from public.competition_team_members m
          join public.players p on p.id=m.player_id
          where m.event_key=p_event_key and m.team_label=o.label and p.role='player'
        )
    ) then
      raise exception 'Sett minst én spiller på hvert lag. Velg Deltar ikke for de andre.';
    end if;
    if v_comp.status='draft' and v_comp.kind in ('individual','team') then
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
