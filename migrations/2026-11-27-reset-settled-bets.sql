-- Draft migration: allow the administrators to reverse a settled individual
-- or team betting event. All changes are compensating ledger entries so the
-- financial audit trail is retained.

create or replace function public.admin_reset_competition(p_event_key text)
returns void
language plpgsql
security definer
set search_path=public
as $$
declare
  v_comp public.competitions%rowtype;
  v_result record;
  v_player uuid;
  v_award integer;
  v_return integer;
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;

  perform pg_advisory_xact_lock(884291);
  select * into v_comp
    from public.competitions
    where event_key=p_event_key
    for update;

  if v_comp.event_key is null or v_comp.kind not in ('individual','team') then
    raise exception 'Ukjent konkurranse';
  end if;

  if v_comp.status in ('open','closed') then
    if exists(select 1 from public.competition_results where event_key=p_event_key) then
      raise exception 'Konkurransen har registrerte resultater';
    end if;

    insert into public.ledger(from_player,to_player,amount,reason)
      select null,b.player_id,sum(b.stake)::integer,
        left('Tilbakeført innsats ved nullstilling: '||v_comp.title,250)
      from public.competition_bets b
      where b.event_key=p_event_key
      group by b.player_id
      having sum(b.stake)>0;

    delete from public.competition_bets where event_key=p_event_key;
    update public.competitions set status='draft' where event_key=p_event_key;
    return;
  end if;

  if v_comp.status<>'settled' then
    raise exception 'Bare åpne, stengte eller oppgjorte konkurranser kan nullstilles';
  end if;
  if not exists(select 1 from public.competition_results where event_key=p_event_key) then
    raise exception 'Oppgjøret mangler registrerte resultater';
  end if;

  -- Return every original stake.
  insert into public.ledger(from_player,to_player,amount,reason)
    select null,b.player_id,sum(b.stake)::integer,
      left('Tilbakeført innsats ved angret oppgjør: '||v_comp.title,250)
    from public.competition_bets b
    where b.event_key=p_event_key
    group by b.player_id
    having sum(b.stake)>0;

  -- Revoke any betting payouts paid for the first-place outcome.
  for v_result in
    select b.player_id,b.stake,b.odds_snapshot
    from public.competition_bets b
    join public.competition_results r
      on r.event_key=b.event_key and r.outcome_id=b.outcome_id
    where b.event_key=p_event_key and r.placement=1
  loop
    v_return:=round(v_result.stake*v_result.odds_snapshot)::integer;
    if v_return>0 then
      insert into public.ledger(from_player,to_player,amount,reason)
        values(v_result.player_id,null,v_return,
          left('Tilbakeført bettinggevinst: '||v_comp.title,250));
    end if;
  end loop;

  -- Revoke first, second and third place competition prizes.
  for v_result in
    select r.placement,o.label
    from public.competition_results r
    join public.competition_outcomes o on o.id=r.outcome_id
    where r.event_key=p_event_key
  loop
    v_award:=case v_result.placement
      when 1 then v_comp.first_place_coins
      when 2 then v_comp.second_place_coins
      else v_comp.third_place_coins
    end;

    if v_award>0 and v_comp.kind='team' then
      for v_player in
        select m.player_id
        from public.competition_team_members m
        join public.players p on p.id=m.player_id
        where m.event_key=p_event_key
          and m.team_label=v_result.label
          and p.role='player'
      loop
        insert into public.ledger(from_player,to_player,amount,reason)
          values(v_player,null,v_award,
            left('Tilbakeført konkurransepremie: '||v_comp.title||' · '||v_result.placement||'. plass',250));
      end loop;
    elsif v_award>0 and v_comp.kind='individual' then
      select id into v_player
      from public.players
      where role='player' and display_name=v_result.label;
      if v_player is not null then
        insert into public.ledger(from_player,to_player,amount,reason)
          values(v_player,null,v_award,
            left('Tilbakeført konkurransepremie: '||v_comp.title||' · '||v_result.placement||'. plass',250));
      end if;
    end if;
  end loop;

  delete from public.competition_results where event_key=p_event_key;
  delete from public.competition_bets where event_key=p_event_key;
  update public.competitions set status='draft' where event_key=p_event_key;
end;
$$;

revoke all on function public.admin_reset_competition(text) from public,anon;
grant execute on function public.admin_reset_competition(text) to authenticated;
