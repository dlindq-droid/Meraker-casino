-- Admins can adjust the odds on an accepted challenge for future side bets.
-- Existing challenges keep their matchup, activity and stakes. Existing side
-- bets keep their stored odds (2.00) and are settled using that snapshot.

alter table public.challenge_matches
  add column if not exists challenger_odds numeric(6,2) not null default 2.00,
  add column if not exists opponent_odds numeric(6,2) not null default 2.00;

alter table public.challenge_matches
  drop constraint if exists challenge_matches_challenger_odds_check;
alter table public.challenge_matches
  add constraint challenge_matches_challenger_odds_check
  check (challenger_odds between 1.01 and 100.00);
alter table public.challenge_matches
  drop constraint if exists challenge_matches_opponent_odds_check;
alter table public.challenge_matches
  add constraint challenge_matches_opponent_odds_check
  check (opponent_odds between 1.01 and 100.00);

alter table public.challenge_bets
  drop constraint if exists challenge_bets_odds_snapshot_check;
alter table public.challenge_bets
  add constraint challenge_bets_odds_snapshot_check
  check (odds_snapshot between 1.01 and 100.00);

create or replace function public.admin_set_challenge_odds(
  p_id uuid,
  p_challenger_odds numeric,
  p_opponent_odds numeric
)
returns void
language plpgsql
security definer
set search_path=public
as $$
declare
  v_status text;
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;
  if p_challenger_odds is null or p_challenger_odds<1.01 or p_challenger_odds>100 then
    raise exception 'Oddsen må være mellom 1,01 og 100,00';
  end if;
  if p_opponent_odds is null or p_opponent_odds<1.01 or p_opponent_odds>100 then
    raise exception 'Oddsen må være mellom 1,01 og 100,00';
  end if;

  select status into v_status
    from public.challenge_matches
    where id=p_id
    for update;
  if v_status is distinct from 'accepted' then
    raise exception 'Odds kan bare endres mens duellen er åpen';
  end if;

  update public.challenge_matches
    set challenger_odds=p_challenger_odds,
        opponent_odds=p_opponent_odds
    where id=p_id;
end;
$$;
revoke all on function public.admin_set_challenge_odds(uuid,numeric,numeric) from public,anon;
grant execute on function public.admin_set_challenge_odds(uuid,numeric,numeric) to authenticated;

create or replace function public.place_challenge_bet(
  p_challenge_id uuid,
  p_outcome_player uuid,
  p_stake integer
)
returns uuid
language plpgsql
security definer
set search_path=public
as $$
declare
  v_player uuid;
  v_match public.challenge_matches%rowtype;
  v_limit integer;
  v_bet uuid;
  v_odds numeric(6,2);
begin
  v_player:=public.my_player_id();
  if v_player is null then
    raise exception 'Logg inn først';
  end if;
  if p_stake is null or p_stake<1 then
    raise exception 'Innsatsen må være minst én mynt';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_challenge_id::text||':'||v_player::text,0));
  select * into v_match
    from public.challenge_matches
    where id=p_challenge_id and status='accepted'
    for update;
  if v_match.id is null then
    raise exception 'Denne utfordringen er ikke åpen for betting';
  end if;
  if v_player in (v_match.challenger_id,v_match.opponent_id) then
    raise exception 'Du kan ikke bette på din egen utfordring';
  end if;
  if p_outcome_player=v_match.challenger_id then
    v_odds:=v_match.challenger_odds;
  elsif p_outcome_player=v_match.opponent_id then
    v_odds:=v_match.opponent_odds;
  else
    raise exception 'Velg en av deltakerne i utfordringen';
  end if;

  select bet_limit into v_limit from public.challenge_settings where id=1;
  if p_stake>coalesce(v_limit,20) then
    raise exception 'Maksinnsats på denne utfordringen er % mynter',coalesce(v_limit,20);
  end if;
  if public.player_balance(v_player)<p_stake then
    raise exception 'Du har ikke nok mynter på saldoen';
  end if;

  insert into public.challenge_bets(
    challenge_id,bettor_id,outcome_player_id,stake,odds_snapshot
  ) values (
    p_challenge_id,v_player,p_outcome_player,p_stake,v_odds
  ) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason)
    values(v_player,null,p_stake,left('Challenge sidebet · '||v_match.activity,250));
  return v_bet;
end;
$$;

create or replace function public.admin_settle_challenge(
  p_id uuid,
  p_winner uuid,
  p_reward integer
)
returns void
language plpgsql
security definer
set search_path=public
as $$
declare
  v_challenge public.challenge_matches%rowtype;
  v_bet public.challenge_bets%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;
  if p_reward<0 then
    raise exception 'Premien kan ikke være negativ';
  end if;

  select * into v_challenge
    from public.challenge_matches
    where id=p_id and status='accepted'
    for update;
  if v_challenge.id is null or p_winner not in (v_challenge.challenger_id,v_challenge.opponent_id) then
    raise exception 'Ugyldig utfordring eller vinner';
  end if;

  if v_challenge.matched_stake>0 then
    insert into public.ledger(from_player,to_player,amount,reason)
      values(null,p_winner,v_challenge.matched_stake*2,left('Challenge · duellpott: '||v_challenge.activity,250));
  end if;
  if p_reward>0 then
    insert into public.ledger(from_player,to_player,amount,reason)
      values(null,p_winner,p_reward,left('Challenge · ekstrapremie: '||v_challenge.activity,250));
  end if;

  for v_bet in
    select * from public.challenge_bets
    where challenge_id=p_id and not settled
    for update
  loop
    if v_bet.outcome_player_id=p_winner then
      insert into public.ledger(from_player,to_player,amount,reason)
        values(
          null,
          v_bet.bettor_id,
          round(v_bet.stake*v_bet.odds_snapshot)::integer,
          left('Challenge sidebet vunnet · '||v_challenge.activity,250)
        );
    end if;
    update public.challenge_bets set settled=true where id=v_bet.id;
  end loop;

  update public.challenge_matches
    set status='completed',winner_id=p_winner,reward_coins=p_reward,settled_at=now()
    where id=p_id;
end;
$$;

revoke all on function public.place_challenge_bet(uuid,uuid,integer),
  public.admin_settle_challenge(uuid,uuid,integer)
  from public,anon;
grant execute on function public.place_challenge_bet(uuid,uuid,integer),
  public.admin_settle_challenge(uuid,uuid,integer)
  to authenticated;
