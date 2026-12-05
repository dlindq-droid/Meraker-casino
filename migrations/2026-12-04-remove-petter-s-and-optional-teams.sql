begin;

-- Keep transaction history auditable and make every adjustment visible in
-- player balance history and the bank graph.
alter table public.ledger
  add column if not exists competition_event_key text
  references public.competitions(event_key) on delete set null;

create index if not exists ledger_competition_event_key_idx
  on public.ledger(competition_event_key)
  where competition_event_key is not null;

-- Allow retired participants to remain in historical records without being
-- considered active players by the existing roster functions.
alter table public.players drop constraint if exists players_role_check;
alter table public.players add constraint players_role_check
  check (role in ('player','admin','inactive'));

-- Snapshot all bets on Petter S before removing their outcomes.
create temporary table _petter_s_bets on commit drop as
select b.id,b.event_key,b.player_id,b.outcome_id,b.stake,b.odds_snapshot,c.title
from public.competition_bets b
join public.competition_outcomes o on o.id=b.outcome_id and o.label='Petter S'
join public.competitions c on c.event_key=b.event_key;

-- Return every stake to its bettor. The original debit is retained as an
-- audit record; this matching credit nets it out in balances and charts.
insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
select null,b.player_id,sum(b.stake)::integer,
       left('Betting refundert · Petter S fjernet · '||b.title,250),b.event_key
from _petter_s_bets b
group by b.event_key,b.player_id,b.title;

-- Reverse payouts previously paid to bets that won because Petter S was the
-- selected winner. Stake refunds above remain intact.
insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
select b.player_id,null,
       sum(round(b.stake*b.odds_snapshot)::integer)::integer,
       left('Bettinggevinst reversert · Petter S fjernet · '||c.title,250),b.event_key
from _petter_s_bets b
join public.competition_results r
  on r.event_key=b.event_key and r.outcome_id=b.outcome_id and r.placement=1
join public.competitions c on c.event_key=b.event_key
group by b.event_key,b.player_id,c.title;

delete from public.competition_bets b
using _petter_s_bets s
where b.id=s.id;

-- Keep outcomes required to explain already-settled historical results.
delete from public.competition_outcomes o
where o.label='Petter S'
  and not exists(select 1 from public.competition_results r where r.outcome_id=o.id);

-- Preserve Petter S's account and historical records while excluding him from
-- logins, current rosters, new competitions, and future payouts.
update public.players set role='inactive'
where display_name='Petter S' and role='player';

delete from public.competition_team_members m
using public.players p, public.competitions c
where m.player_id=p.id and m.event_key=c.event_key
  and p.display_name='Petter S' and p.role='inactive'
  and c.kind='team' and c.status<>'settled';

-- Team competitions may open with a subset of players. Each configured team
-- still needs at least one active participant.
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
      select 1 from public.competition_outcomes o
      where o.event_key=p_event_key and not exists(
        select 1 from public.competition_team_members m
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

-- Do not accept direct API bets on inactive individual outcomes.
create or replace function public.place_competition_bet(p_event_key text,p_outcome_id uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_odds numeric; v_label text; v_title text; v_kind text;
  v_bet uuid; v_used integer; v_limit integer;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan bette'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_event_key||':'||v_player::text,0));
  select c.title,c.kind into v_title,v_kind from public.competitions c
  where c.event_key=p_event_key and c.status='open' for update;
  if v_title is null then raise exception 'Bettingen er stengt'; end if;
  v_limit:=case when v_kind='roulette' then 25 else 20 end;
  select o.odds,o.label into v_odds,v_label from public.competition_outcomes o
  where o.id=p_outcome_id and o.event_key=p_event_key;
  if v_odds is null then raise exception 'Ugyldig utfall eller odds'; end if;
  if v_kind='individual' and not exists(
    select 1 from public.players p where p.display_name=v_label and p.role in ('player','admin')
  ) then raise exception 'Dette utfallet er ikke lenger med i spillet'; end if;
  select coalesce(sum(b.stake),0)::integer into v_used from public.competition_bets b
  where b.event_key=p_event_key and b.player_id=v_player;
  if v_used+p_stake>v_limit then raise exception 'Maks % mynter totalt per deltaker på dette spillet',v_limit; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter på saldoen'; end if;
  insert into public.competition_bets(event_key,player_id,outcome_id,stake,odds_snapshot)
  values(p_event_key,v_player,p_outcome_id,p_stake,v_odds) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
  values(v_player,null,p_stake,left('Betting: '||v_title,250),p_event_key);
  return v_bet;
end $$;

revoke all on function public.place_competition_bet(text,uuid,integer) from public,anon;
grant execute on function public.place_competition_bet(text,uuid,integer) to authenticated;

commit;
