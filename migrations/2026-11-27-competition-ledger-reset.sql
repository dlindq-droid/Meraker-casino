-- Draft migration: connect competition transactions to their competition so
-- resetting one event removes only that event's balance and graph history.

alter table public.ledger
  add column if not exists competition_event_key text
  references public.competitions(event_key) on delete set null;

create index if not exists ledger_competition_event_key_idx
  on public.ledger(competition_event_key)
  where competition_event_key is not null;

-- Backfill old rows only where the title identifies one competition. This
-- avoids assigning a reused Free betting title to the wrong event.
with unique_titles as (
  select title,min(event_key) as event_key
  from public.competitions
  group by title
  having count(*)=1
)
update public.ledger l
set competition_event_key=c.event_key
from unique_titles c
where l.competition_event_key is null
  and (
    l.reason=left('Betting: '||c.title,250)
    or l.reason=left('Bettinggevinst: '||c.title,250)
    or l.reason=left(c.title||' · 1. plass',250)
    or l.reason=left(c.title||' · 2. plass',250)
    or l.reason=left(c.title||' · 3. plass',250)
    or l.reason=left('Tilbakeført innsats ved nullstilling: '||c.title,250)
    or l.reason=left('Tilbakeført innsats ved angret oppgjør: '||c.title,250)
    or l.reason=left('Tilbakeført bettinggevinst: '||c.title,250)
    or l.reason like left('Tilbakeført konkurransepremie: '||c.title||' · %',250)
  );

create or replace function public.place_competition_bet(p_event_key text,p_outcome_id uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_odds numeric; v_title text; v_kind text; v_bet uuid; v_used integer; v_limit integer;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan bette'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_event_key||':'||v_player::text,0));
  select c.title,c.kind into v_title,v_kind from public.competitions c where c.event_key=p_event_key and c.status='open' for update;
  if v_title is null then raise exception 'Bettingen er stengt'; end if;
  v_limit:=case when v_kind='roulette' then 25 else 20 end;
  select o.odds into v_odds from public.competition_outcomes o where o.id=p_outcome_id and o.event_key=p_event_key;
  if v_odds is null then raise exception 'Ugyldig utfall eller odds'; end if;
  select coalesce(sum(b.stake),0)::integer into v_used from public.competition_bets b where b.event_key=p_event_key and b.player_id=v_player;
  if v_used+p_stake>v_limit then raise exception 'Maks % mynter totalt per deltaker på dette spillet',v_limit; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter på saldoen'; end if;
  insert into public.competition_bets(event_key,player_id,outcome_id,stake,odds_snapshot)
    values(p_event_key,v_player,p_outcome_id,p_stake,v_odds) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
    values(v_player,null,p_stake,left('Betting: '||v_title,250),p_event_key);
  return v_bet;
end $$;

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
        if v_award>0 then
          insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
            values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250),p_event_key);
        end if;
      end loop;
      if v_award>0 and not exists(select 1 from public.competition_team_members where event_key=p_event_key and team_label=v_label) then raise exception 'Ingen spillere er satt på %',v_label; end if;
    elsif v_comp.kind='individual' then
      select id,role into v_player,v_role from public.players where role in ('player','admin') and display_name=v_label;
      if v_player is null then raise exception 'Deltaker ikke funnet for utfallet %',v_label; end if;
      if v_award>0 and v_role='player' then
        insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
          values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250),p_event_key);
      end if;
    end if;
  end loop;

  for v_bet in select b.player_id,b.stake,b.odds_snapshot from public.competition_bets b join public.competition_results r on r.event_key=b.event_key and r.outcome_id=b.outcome_id where b.event_key=p_event_key and r.placement=1 loop
    v_return:=round(v_bet.stake*v_bet.odds_snapshot)::integer;
    if v_return>0 then
      insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
        values(null,v_bet.player_id,v_return,left('Bettinggevinst: '||v_comp.title,250),p_event_key);
    end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;

create or replace function public.admin_reset_competition(p_event_key text)
returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind not in ('individual','team') then raise exception 'Ukjent konkurranse'; end if;
  if v_comp.status not in ('open','closed','settled') then raise exception 'Bare åpne, stengte eller oppgjorte konkurranser kan nullstilles'; end if;
  if v_comp.status='settled' and not exists(select 1 from public.competition_results where event_key=p_event_key) then raise exception 'Oppgjøret mangler registrerte resultater'; end if;
  if v_comp.status<>'settled' and exists(select 1 from public.competition_results where event_key=p_event_key) then raise exception 'Konkurransen har registrerte resultater'; end if;

  -- Removing the event's tagged ledger entries restores balances and removes
  -- its transactions from participant history and the bank graph in one step.
  delete from public.ledger where competition_event_key=p_event_key;
  delete from public.competition_results where event_key=p_event_key;
  delete from public.competition_bets where event_key=p_event_key;
  update public.competitions set status='draft' where event_key=p_event_key;
end $$;

revoke all on function public.place_competition_bet(text,uuid,integer) from public,anon;
grant execute on function public.place_competition_bet(text,uuid,integer) to authenticated;
revoke all on function public.admin_settle_competition(text,jsonb) from public,anon;
grant execute on function public.admin_settle_competition(text,jsonb) to authenticated;
revoke all on function public.admin_reset_competition(text) from public,anon;
grant execute on function public.admin_reset_competition(text) to authenticated;
