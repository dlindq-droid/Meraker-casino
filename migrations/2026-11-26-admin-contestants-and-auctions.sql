-- Optional admin contestants and four additional auction lots.
-- Admins can be selected in individual competitions or teams. They never
-- receive competition awards; bets on their outcomes are settled as usual.

create or replace function public.competition_roster()
returns table(id uuid,display_name text,role text)
language sql stable security definer set search_path=public as $$
  select p.id,p.display_name,p.role
  from public.players p
  where p.role in ('player','admin') and auth.uid() is not null
  order by case when p.role='player' then 0 else 1 end,p.created_at
$$;
revoke all on function public.competition_roster() from public,anon;
grant execute on function public.competition_roster() to authenticated;

create or replace function public.admin_set_competition_admins(p_event_key text,p_admin_ids uuid[])
returns void language plpgsql security definer set search_path=public as $$
declare v_admin record; v_order smallint; v_ids uuid[]:=coalesce(p_admin_ids,'{}'::uuid[]);
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and kind='individual' and status='draft') then
    raise exception 'Arrangører kan bare velges før betting åpner';
  end if;
  if exists(select 1 from unnest(v_ids) as chosen(id) where not exists(select 1 from public.players p where p.id=chosen.id and p.role='admin')) then
    raise exception 'Ugyldig arrangør';
  end if;
  for v_admin in select id,display_name from public.players where role='admin' loop
    if v_admin.id=any(v_ids) then
      select (coalesce(max(sort_order),0)+1)::smallint into v_order from public.competition_outcomes where event_key=p_event_key;
      insert into public.competition_outcomes(event_key,label,odds,sort_order)
        values(p_event_key,v_admin.display_name,2.00,v_order)
        on conflict(event_key,label) do nothing;
    else
      delete from public.competition_outcomes where event_key=p_event_key and label=v_admin.display_name;
    end if;
  end loop;
end $$;
revoke all on function public.admin_set_competition_admins(text,uuid[]) from public,anon;
grant execute on function public.admin_set_competition_admins(text,uuid[]) to authenticated;

create or replace function public.admin_assign_competition_team(
  p_event_key text,p_player_id uuid,p_team_label text
) returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_team_label is not null and p_team_label not in ('Lag 1','Lag 2','Lag 3') then raise exception 'Ukjent lag'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and kind='team' and status='draft') then
    raise exception 'Lag kan bare settes før betting åpner';
  end if;
  if not exists(select 1 from public.players where id=p_player_id and role in ('player','admin')) then raise exception 'Ukjent deltaker'; end if;
  if p_team_label is null then
    delete from public.competition_team_members where event_key=p_event_key and player_id=p_player_id;
    return;
  end if;
  insert into public.competition_team_members(event_key,player_id,team_label)
    values(p_event_key,p_player_id,p_team_label)
    on conflict(event_key,player_id) do update set team_label=excluded.team_label;
end $$;

create or replace function public.admin_set_competition_teams(
  p_event_key text,p_assignments jsonb
) returns void language plpgsql security definer set search_path=public as $$
declare v_item jsonb; v_player uuid; v_team text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and kind='team' and status='draft') then
    raise exception 'Lag kan bare settes før betting åpner';
  end if;
  if jsonb_typeof(p_assignments)<>'array' then raise exception 'Ugyldig lagoppsett'; end if;
  delete from public.competition_team_members where event_key=p_event_key;
  for v_item in select value from jsonb_array_elements(p_assignments) loop
    v_player:=nullif(v_item->>'player_id','')::uuid;
    v_team:=v_item->>'team_label';
    if v_team not in ('Lag 1','Lag 2','Lag 3') then raise exception 'Ukjent lag'; end if;
    if not exists(select 1 from public.players where id=v_player and role in ('player','admin')) then raise exception 'Ukjent deltaker'; end if;
    insert into public.competition_team_members(event_key,player_id,team_label)
      values(p_event_key,v_player,v_team);
  end loop;
end $$;
revoke all on function public.admin_assign_competition_team(text,uuid,text),public.admin_set_competition_teams(text,jsonb) from public,anon;
grant execute on function public.admin_assign_competition_team(text,uuid,text),public.admin_set_competition_teams(text,jsonb) to authenticated;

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
    update public.competitions set status='open' where event_key=p_event_key;
  else
    if v_comp.status<>'open' then raise exception 'Bettingen er ikke åpen'; end if;
    update public.competitions set status='closed' where event_key=p_event_key;
  end if;
end $$;
revoke all on function public.admin_set_competition_state(text,boolean) from public,anon;
grant execute on function public.admin_set_competition_state(text,boolean) to authenticated;

create or replace function public.admin_settle_competition(p_event_key text,p_results jsonb)
returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype; v_item jsonb; v_outcome uuid; v_place integer;
  v_label text; v_award integer; v_player uuid; v_role text; v_expected integer:=0; v_seen integer:=0;
  v_bet record; v_return integer;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.status<>'closed' then raise exception 'Oppgaven må være stengt før oppgjør'; end if;
  if jsonb_typeof(p_results)<>'array' or jsonb_array_length(p_results)=0 then raise exception 'Registrer minst én plassering'; end if;
  for v_item in select value from jsonb_array_elements(p_results) loop
    v_outcome:=nullif(v_item->>'outcome_id','')::uuid;
    v_place:=nullif(v_item->>'placement','')::integer;
    if v_place not between 1 and 3 or not exists(select 1 from public.competition_outcomes where id=v_outcome and event_key=p_event_key) then
      raise exception 'Ugyldig plassering eller utfall';
    end if;
    insert into public.competition_results(event_key,outcome_id,placement) values(p_event_key,v_outcome,v_place);
    v_seen:=v_seen+1;
  end loop;
  select count(*) into v_expected from jsonb_array_elements(p_results);
  if v_seen<>v_expected then raise exception 'Resultatene kunne ikke registreres'; end if;
  for v_item in select value from jsonb_array_elements(p_results) loop
    v_outcome:=nullif(v_item->>'outcome_id','')::uuid;
    v_place:=nullif(v_item->>'placement','')::integer;
    select label into v_label from public.competition_outcomes where id=v_outcome;
    v_award:=case v_place when 1 then v_comp.first_place_coins when 2 then v_comp.second_place_coins else v_comp.third_place_coins end;
    if v_comp.kind='team' then
      for v_player in select m.player_id from public.competition_team_members m join public.players p on p.id=m.player_id where m.event_key=p_event_key and m.team_label=v_label and p.role='player' loop
        if v_award>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250)); end if;
      end loop;
      if v_award>0 and not exists(select 1 from public.competition_team_members where event_key=p_event_key and team_label=v_label) then raise exception 'Ingen spillere er satt på %',v_label; end if;
    elsif v_comp.kind='individual' then
      select id,role into v_player,v_role from public.players where role in ('player','admin') and display_name=v_label;
      if v_player is null then raise exception 'Deltaker ikke funnet for utfallet %',v_label; end if;
      if v_award>0 and v_role='player' then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250)); end if;
    end if;
  end loop;
  for v_bet in select b.player_id,b.stake,b.odds_snapshot from public.competition_bets b join public.competition_results r on r.event_key=b.event_key and r.outcome_id=b.outcome_id where b.event_key=p_event_key and r.placement=1 loop
    v_return:=round(v_bet.stake*v_bet.odds_snapshot)::integer;
    if v_return>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_bet.player_id,v_return,left('Bettinggevinst: '||v_comp.title,250)); end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;
revoke all on function public.admin_settle_competition(text,jsonb) from public,anon;
grant execute on function public.admin_settle_competition(text,jsonb) to authenticated;

-- Rename the four existing lots and add one second auction for each privilege/day.
update public.auction_lots set title='Fredag · ekstra utfordring · auksjon 1' where lot_key='fri-extra-challenge';
update public.auction_lots set title='Fredag · avslag på utfordring · auksjon 1' where lot_key='fri-decline-challenge';
update public.auction_lots set title='Lørdag · ekstra utfordring · auksjon 1' where lot_key='sat-extra-challenge';
update public.auction_lots set title='Lørdag · avslag på utfordring · auksjon 1' where lot_key='sat-decline-challenge';
insert into public.auction_lots(lot_key,title,privilege) values
 ('fri-extra-challenge-2','Fredag · ekstra utfordring · auksjon 2','extra_challenge'),
 ('fri-decline-challenge-2','Fredag · avslag på utfordring · auksjon 2','decline_challenge'),
 ('sat-extra-challenge-2','Lørdag · ekstra utfordring · auksjon 2','extra_challenge'),
 ('sat-decline-challenge-2','Lørdag · avslag på utfordring · auksjon 2','decline_challenge')
on conflict(lot_key) do update set title=excluded.title,privilege=excluded.privilege;
