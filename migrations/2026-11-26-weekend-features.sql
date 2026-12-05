-- Meråker Casino: mobile-era weekend features.
-- No existing balances or game results are rewritten by this migration.

-- Roulette uses ordinary decimal odds and a maximum stake of 25.
alter table public.competition_bets drop constraint if exists competition_bets_stake_check;
alter table public.competition_bets add constraint competition_bets_stake_check check (stake between 1 and 25);
-- Rename the prior white option. If a red option already exists, move old
-- bets to it and remove the duplicate white option safely.
do $$
declare v_white uuid; v_red uuid;
begin
  select id into v_white from public.competition_outcomes where event_key='roulette-lordag' and label='Hvit' limit 1;
  select id into v_red from public.competition_outcomes where event_key='roulette-lordag' and label='Rød' limit 1;
  if v_white is not null and v_red is not null then
    update public.competition_bets set outcome_id=v_red where outcome_id=v_white;
    delete from public.competition_results where outcome_id=v_white;
    delete from public.competition_outcomes where id=v_white;
  elsif v_white is not null then
    update public.competition_outcomes set label='Rød' where id=v_white;
  end if;
end $$;
update public.competition_outcomes set odds=case label when 'Rød' then 2.00 when 'Svart' then 2.00 when 'Grønn' then 36.00 else odds end
  where event_key='roulette-lordag';
update public.competitions set description='Velg rød eller svart til odds 2,00, eller grønn til odds 36,00. Maks 25 mynter totalt per spiller.' where event_key='roulette-lordag';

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
  insert into public.competition_bets(event_key,player_id,outcome_id,stake,odds_snapshot) values(p_event_key,v_player,p_outcome_id,p_stake,v_odds) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_player,null,p_stake,left('Betting: '||v_title,250));
  return v_bet;
end $$;
revoke all on function public.place_competition_bet(text,uuid,integer) from public,anon;
grant execute on function public.place_competition_bet(text,uuid,integer) to authenticated;

-- Admins can create as many free betting events as needed. Outcomes are the
-- current participants or the three team labels; admins enter odds in the app.
create or replace function public.admin_create_free_bet(p_title text,p_description text,p_kind text)
returns text language plpgsql security definer set search_path=public as $$
declare v_key text; v_sort integer; v_player record;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_kind not in ('individual','team') then raise exception 'Velg individuell eller lag'; end if;
  if coalesce(trim(p_title),'')='' or coalesce(trim(p_description),'')='' then raise exception 'Fyll inn tittel og oppgavetekst'; end if;
  v_key:='freebet-'||replace(gen_random_uuid()::text,'-','');
  select coalesce(max(sort_order),0)+1 into v_sort from public.competitions;
  insert into public.competitions(event_key,sort_order,title,kind,description,status)
    values(v_key,v_sort,left(trim(p_title),100),p_kind,left(trim(p_description),2000),'draft');
  if p_kind='team' then
    insert into public.competition_outcomes(event_key,label,odds,sort_order) values
      (v_key,'Lag 1',null,1),(v_key,'Lag 2',null,2),(v_key,'Lag 3',null,3);
  else
    for v_player in select display_name,row_number() over(order by display_name)::smallint as n from public.players where role='player' loop
      insert into public.competition_outcomes(event_key,label,odds,sort_order) values(v_key,v_player.display_name,null,v_player.n);
    end loop;
  end if;
  return v_key;
end $$;

create or replace function public.admin_set_free_bet_mode(p_event_key text,p_kind text)
returns void language plpgsql security definer set search_path=public as $$
declare v_player record;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_kind not in ('individual','team') then raise exception 'Velg individuell eller lag'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and event_key like 'freebet-%' and status='draft') then raise exception 'Free betting-oppgaven er låst'; end if;
  delete from public.competition_outcomes where event_key=p_event_key;
  delete from public.competition_team_members where event_key=p_event_key;
  update public.competitions set kind=p_kind where event_key=p_event_key;
  if p_kind='team' then
    insert into public.competition_outcomes(event_key,label,odds,sort_order) values
      (p_event_key,'Lag 1',null,1),(p_event_key,'Lag 2',null,2),(p_event_key,'Lag 3',null,3);
  else
    for v_player in select display_name,row_number() over(order by display_name)::smallint as n from public.players where role='player' loop
      insert into public.competition_outcomes(event_key,label,odds,sort_order) values(p_event_key,v_player.display_name,null,v_player.n);
    end loop;
  end if;
end $$;
revoke all on function public.admin_create_free_bet(text,text,text),public.admin_set_free_bet_mode(text,text) from public,anon;
grant execute on function public.admin_create_free_bet(text,text,text),public.admin_set_free_bet_mode(text,text) to authenticated;

-- Four auction lots: two Friday and two Saturday. Winners receive a privilege.
create table if not exists public.auction_lots(
  lot_key text primary key,title text not null,privilege text not null check(privilege in ('extra_challenge','decline_challenge')),
  status text not null default 'draft' check(status in ('draft','open','closed','settled')),
  winner_id uuid references public.players(id),winning_bid integer check(winning_bid is null or winning_bid>0),
  created_at timestamptz not null default now()
);
insert into public.auction_lots(lot_key,title,privilege) values
 ('fri-extra-challenge','Fredag · utfordre en motstander én ekstra gang','extra_challenge'),
 ('fri-decline-challenge','Fredag · avslå én utfordring','decline_challenge'),
 ('sat-extra-challenge','Lørdag · utfordre en motstander én ekstra gang','extra_challenge'),
 ('sat-decline-challenge','Lørdag · avslå én utfordring','decline_challenge')
on conflict(lot_key) do nothing;
create table if not exists public.player_privileges(
  id uuid primary key default gen_random_uuid(),player_id uuid not null references public.players(id),
  privilege text not null check(privilege in ('extra_challenge','decline_challenge')),
  source_lot text references public.auction_lots(lot_key),used_at timestamptz,created_at timestamptz not null default now(),
  unique(source_lot)
);
alter table public.auction_lots enable row level security;
alter table public.player_privileges enable row level security;
revoke all on public.auction_lots,public.player_privileges from public,anon,authenticated;
grant select on public.auction_lots,public.player_privileges to authenticated;
create policy "auction lots visible" on public.auction_lots for select to authenticated using(true);
create policy "own privileges or admin" on public.player_privileges for select to authenticated using(public.is_admin() or player_id=public.my_player_id());

create or replace function public.submit_bid(p_auction text,p_amount integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_status text;
begin
  v_id:=public.my_player_id();
  if v_id is null or public.is_admin() then raise exception 'Bare deltakere kan by'; end if;
  select status into v_status from public.auction_lots where lot_key=p_auction for update;
  if v_status is distinct from 'open' then raise exception 'Denne auksjonen er ikke åpen'; end if;
  if p_amount<=0 or p_amount>public.player_balance(v_id) then raise exception 'Ugyldig bud eller manglende dekning'; end if;
  insert into public.bids(player_id,auction,amount) values(v_id,p_auction,p_amount)
    on conflict(player_id,auction) do update set amount=excluded.amount,created_at=now();
end $$;
create or replace function public.admin_set_auction_state(p_lot_key text,p_open boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_status text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select status into v_status from public.auction_lots where lot_key=p_lot_key for update;
  if v_status is null then raise exception 'Ukjent auksjon'; end if;
  if p_open then
    if v_status not in ('draft','closed') then raise exception 'Auksjonen kan ikke åpnes nå'; end if;
    update public.auction_lots set status='open' where lot_key=p_lot_key;
  else
    if v_status<>'open' then raise exception 'Auksjonen er ikke åpen'; end if;
    update public.auction_lots set status='closed' where lot_key=p_lot_key;
  end if;
end $$;
create or replace function public.admin_settle_auction(p_auction text)
returns text language plpgsql security definer set search_path=public as $$
declare v_lot public.auction_lots%rowtype; v_bid public.bids%rowtype; v_name text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_lot from public.auction_lots where lot_key=p_auction for update;
  if v_lot.status<>'closed' then raise exception 'Lukk auksjonen før oppgjør'; end if;
  select * into v_bid from public.bids where auction=p_auction order by amount desc,created_at asc limit 1;
  if v_bid.id is null then raise exception 'Ingen bud'; end if;
  if public.player_balance(v_bid.player_id)<v_bid.amount then raise exception 'Vinneren mangler dekning'; end if;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_bid.player_id,null,v_bid.amount,'Auksjon: '||v_lot.title);
  insert into public.player_privileges(player_id,privilege,source_lot) values(v_bid.player_id,v_lot.privilege,v_lot.lot_key);
  update public.auction_lots set status='settled',winner_id=v_bid.player_id,winning_bid=v_bid.amount where lot_key=p_auction;
  select display_name into v_name from public.players where id=v_bid.player_id;
  delete from public.bids where auction=p_auction;
  return v_name||' vant «'||v_lot.title||'» for '||v_bid.amount||' mynter';
end $$;
revoke all on function public.admin_set_auction_state(text,boolean) from public,anon;
grant execute on function public.admin_set_auction_state(text,boolean) to authenticated;

-- Head-to-head challenges. The initiator chooses beerpong or line toss.
create table if not exists public.challenge_matches(
  id uuid primary key default gen_random_uuid(),challenger_id uuid not null references public.players(id),
  opponent_id uuid not null references public.players(id),activity text not null check(activity in ('Beerpong','Kast nærmest streken')),
  status text not null default 'pending' check(status in ('pending','accepted','waived','completed')),
  extra_privilege_id uuid references public.player_privileges(id),winner_id uuid references public.players(id),reward_coins integer,
  created_at timestamptz not null default now(),settled_at timestamptz,
  check(challenger_id<>opponent_id),check(reward_coins is null or reward_coins>=0)
);
create index if not exists challenge_matches_pair_idx on public.challenge_matches(least(challenger_id,opponent_id),greatest(challenger_id,opponent_id));
alter table public.challenge_matches enable row level security;
revoke all on public.challenge_matches from public,anon,authenticated;
grant select on public.challenge_matches to authenticated;
create policy "challenge parties or admin" on public.challenge_matches for select to authenticated using(public.is_admin() or challenger_id=public.my_player_id() or opponent_id=public.my_player_id());

create or replace function public.create_challenge(p_opponent uuid,p_activity text)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_used boolean; v_priv uuid; v_id uuid;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan utfordre'; end if;
  if p_opponent=v_player or not exists(select 1 from public.players where id=p_opponent and role='player') then raise exception 'Velg en annen deltaker'; end if;
  if p_activity not in ('Beerpong','Kast nærmest streken') then raise exception 'Velg en gyldig aktivitet'; end if;
  perform pg_advisory_xact_lock(hashtextextended(least(v_player::text,p_opponent::text)||':'||greatest(v_player::text,p_opponent::text),0));
  if exists(select 1 from public.challenge_matches where status in ('pending','accepted') and least(challenger_id,opponent_id)=least(v_player,p_opponent) and greatest(challenger_id,opponent_id)=greatest(v_player,p_opponent)) then raise exception 'Dere har allerede en utfordring under behandling'; end if;
  select exists(select 1 from public.challenge_matches where extra_privilege_id is null and least(challenger_id,opponent_id)=least(v_player,p_opponent) and greatest(challenger_id,opponent_id)=greatest(v_player,p_opponent)) into v_used;
  if v_used then
    select id into v_priv from public.player_privileges where player_id=v_player and privilege='extra_challenge' and used_at is null order by created_at limit 1 for update;
    if v_priv is null then raise exception 'Dette spillerparet har allerede utfordret hverandre. Vinn en ekstra utfordring på auksjon først.'; end if;
    update public.player_privileges set used_at=now() where id=v_priv;
  end if;
  insert into public.challenge_matches(challenger_id,opponent_id,activity,extra_privilege_id) values(v_player,p_opponent,p_activity,v_priv) returning id into v_id;
  return v_id;
end $$;
create or replace function public.respond_to_challenge(p_id uuid,p_accept boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_priv uuid; v_status text;
begin
  v_player:=public.my_player_id();
  if v_player is null then raise exception 'Logg inn først'; end if;
  if p_accept then
    update public.challenge_matches set status='accepted' where id=p_id and opponent_id=v_player and status='pending';
    if not found then raise exception 'Utfordringen kan ikke endres'; end if;
  else
    select id into v_priv from public.player_privileges where player_id=v_player and privilege='decline_challenge' and used_at is null order by created_at limit 1 for update;
    if v_priv is null then raise exception 'Du trenger et fritak fra auksjonen for å avslå'; end if;
    update public.challenge_matches set status='waived' where id=p_id and opponent_id=v_player and status='pending';
    if not found then raise exception 'Utfordringen kan ikke endres'; end if;
    update public.player_privileges set used_at=now() where id=v_priv;
  end if;
end $$;
create or replace function public.admin_settle_challenge(p_id uuid,p_winner uuid,p_reward integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_challenge public.challenge_matches%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_reward<0 then raise exception 'Premien kan ikke være negativ'; end if;
  select * into v_challenge from public.challenge_matches where id=p_id and status='accepted' for update;
  if v_challenge.id is null or p_winner not in (v_challenge.challenger_id,v_challenge.opponent_id) then raise exception 'Ugyldig utfordring eller vinner'; end if;
  if p_reward>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,p_winner,p_reward,'Challenge · '||v_challenge.activity); end if;
  update public.challenge_matches set status='completed',winner_id=p_winner,reward_coins=p_reward,settled_at=now() where id=p_id;
end $$;
revoke all on function public.create_challenge(uuid,text),public.respond_to_challenge(uuid,boolean),public.admin_settle_challenge(uuid,uuid,integer) from public,anon;
grant execute on function public.create_challenge(uuid,text),public.respond_to_challenge(uuid,boolean),public.admin_settle_challenge(uuid,uuid,integer) to authenticated;

-- Private missions and breakfast guesses. Admins enter rewards when settling,
-- so the amounts can be decided later without changing the schema.
create table if not exists public.secret_missions(
  player_id uuid primary key references public.players(id) on delete cascade,mission_text text not null default '',
  completed boolean not null default false,award_coins integer not null default 0,awarded_at timestamptz
);
insert into public.secret_missions(player_id) select id from public.players where role='player' on conflict do nothing;
create table if not exists public.secret_mission_guesses(
  id uuid primary key default gen_random_uuid(),guesser_id uuid not null references public.players(id),target_id uuid not null references public.players(id),
  guess_text text not null,status text not null default 'pending' check(status in ('pending','correct','incorrect')),
  award_coins integer,created_at timestamptz not null default now(),check(guesser_id<>target_id),unique(guesser_id,target_id)
);
create table if not exists public.secret_mission_config(id integer primary key default 1 check(id=1),guessing_open boolean not null default false);
insert into public.secret_mission_config(id) values(1) on conflict do nothing;
alter table public.secret_missions enable row level security;
alter table public.secret_mission_guesses enable row level security;
alter table public.secret_mission_config enable row level security;
revoke all on public.secret_missions,public.secret_mission_guesses,public.secret_mission_config from public,anon,authenticated;
grant select on public.secret_missions,public.secret_mission_guesses,public.secret_mission_config to authenticated;
create policy "own secret mission or admin" on public.secret_missions for select to authenticated using(public.is_admin() or player_id=public.my_player_id());
create policy "own guesses or admin" on public.secret_mission_guesses for select to authenticated using(public.is_admin() or guesser_id=public.my_player_id());
create policy "mission config visible" on public.secret_mission_config for select to authenticated using(true);
create or replace function public.admin_set_secret_mission(p_player uuid,p_text text)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if not exists(select 1 from public.players where id=p_player and role='player') or coalesce(trim(p_text),'')='' then raise exception 'Velg deltaker og skriv oppdraget'; end if;
  insert into public.secret_missions(player_id,mission_text) values(p_player,left(trim(p_text),1000))
    on conflict(player_id) do update set mission_text=excluded.mission_text,completed=false,award_coins=0,awarded_at=null;
end $$;
create or replace function public.my_secret_mission()
returns table(mission_text text,completed boolean,award_coins integer)
language plpgsql stable security definer set search_path=public as $$
begin
  return query select m.mission_text,m.completed,m.award_coins from public.secret_missions m where m.player_id=public.my_player_id();
end $$;
create or replace function public.admin_award_secret_mission(p_player uuid,p_amount integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_text text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_amount<0 then raise exception 'Premien kan ikke være negativ'; end if;
  select mission_text into v_text from public.secret_missions where player_id=p_player and not completed for update;
  if v_text is null or trim(v_text)='' then raise exception 'Oppdraget er ikke registrert eller allerede gjort opp'; end if;
  if p_amount>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,p_player,p_amount,'Hemmelig oppdrag fullført'); end if;
  update public.secret_missions set completed=true,award_coins=p_amount,awarded_at=now() where player_id=p_player;
end $$;
create or replace function public.admin_set_mission_guessing(p_open boolean)
returns void language plpgsql security definer set search_path=public as $$
begin if not public.is_admin() then raise exception 'Kun administrator'; end if; update public.secret_mission_config set guessing_open=p_open where id=1; end $$;
create or replace function public.submit_secret_mission_guess(p_target uuid,p_guess text)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_guesser uuid; v_id uuid;
begin
  v_guesser:=public.my_player_id();
  if v_guesser is null or p_target=v_guesser or coalesce(trim(p_guess),'')='' then raise exception 'Skriv en gjetning på en annen deltaker'; end if;
  if not (select guessing_open from public.secret_mission_config where id=1) then raise exception 'Gjettingen er ikke åpnet ennå'; end if;
  if not exists(select 1 from public.players where id=p_target and role='player') then raise exception 'Ukjent deltaker'; end if;
  insert into public.secret_mission_guesses(guesser_id,target_id,guess_text) values(v_guesser,p_target,left(trim(p_guess),1000)) returning id into v_id;
  return v_id;
exception when unique_violation then raise exception 'Du har allerede gjettet på denne deltakeren';
end $$;
create or replace function public.admin_settle_secret_guess(p_guess uuid,p_correct boolean,p_amount integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_guess public.secret_mission_guesses%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_amount<0 then raise exception 'Beløpet må oppgis som positivt antall mynter'; end if;
  select * into v_guess from public.secret_mission_guesses where id=p_guess and status='pending' for update;
  if v_guess.id is null then raise exception 'Gjetningen er allerede vurdert'; end if;
  if p_correct then
    if p_amount>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_guess.guesser_id,p_amount,'Riktig gjetning på hemmelig oppdrag'); end if;
    update public.secret_mission_guesses set status='correct',award_coins=p_amount where id=p_guess;
  else
    if public.player_balance(v_guess.guesser_id)<p_amount then raise exception 'Spilleren har ikke nok mynter til feiltrekket'; end if;
    if p_amount>0 then insert into public.ledger(from_player,to_player,amount,reason) values(v_guess.guesser_id,null,p_amount,'Feil gjetning på hemmelig oppdrag'); end if;
    update public.secret_mission_guesses set status='incorrect',award_coins=-p_amount where id=p_guess;
  end if;
end $$;
revoke all on function public.admin_set_secret_mission(uuid,text),public.my_secret_mission(),public.admin_award_secret_mission(uuid,integer),public.admin_set_mission_guessing(boolean),public.submit_secret_mission_guess(uuid,text),public.admin_settle_secret_guess(uuid,boolean,integer) from public,anon;
grant execute on function public.admin_set_secret_mission(uuid,text),public.my_secret_mission(),public.admin_award_secret_mission(uuid,integer),public.admin_set_mission_guessing(boolean),public.submit_secret_mission_guess(uuid,text),public.admin_settle_secret_guess(uuid,boolean,integer) to authenticated;

-- Coin agreements: the proposer is the payer; the counterparty receives the
-- amount when both the counterparty and an admin have approved.
alter table public.contracts add column if not exists amount integer not null default 0 check(amount>=0);
revoke all on function public.propose_contract(uuid,text) from public,anon,authenticated;
create or replace function public.propose_contract(p_other uuid,p_terms text,p_amount integer)
returns void language plpgsql security definer set search_path=public as $$
begin
  if public.my_player_id() is null or p_other=public.my_player_id() or length(trim(p_terms))<3 or p_amount<0 then raise exception 'Ugyldig avtale'; end if;
  if not exists(select 1 from public.players where id=p_other and role='player') then raise exception 'Ukjent motpart'; end if;
  insert into public.contracts(proposer,counterparty,terms,amount) values(public.my_player_id(),p_other,left(trim(p_terms),500),p_amount);
end $$;
create or replace function public.admin_approve_contract(p_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_contract public.contracts%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_contract from public.contracts where id=p_id and status='accepted' for update;
  if v_contract.id is null then raise exception 'Avtalen må godtas av motparten først'; end if;
  if v_contract.amount>0 then
    if public.player_balance(v_contract.proposer)<v_contract.amount then raise exception 'Avsenderen har ikke nok mynter'; end if;
    insert into public.ledger(from_player,to_player,amount,reason) values(v_contract.proposer,v_contract.counterparty,v_contract.amount,'Godkjent avtale');
  end if;
  update public.contracts set status='settled' where id=p_id;
end $$;
create or replace function public.admin_set_contract(p_id uuid,p_status text)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() or p_status not in ('broken','rejected') then raise exception 'Ikke tillatt'; end if;
  update public.contracts set status=p_status where id=p_id and status='accepted';
  if not found then raise exception 'Avtalen kan ikke endres'; end if;
end $$;
revoke all on function public.propose_contract(uuid,text,integer),public.admin_approve_contract(uuid),public.admin_set_contract(uuid,text) from public,anon;
grant execute on function public.propose_contract(uuid,text,integer),public.admin_approve_contract(uuid),public.admin_set_contract(uuid,text) to authenticated;


-- Roulette settles one winning color and pays the decimal total return.
create or replace function public.admin_settle_roulette(p_event_key text,p_outcome_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype; v_label text; v_bet record; v_return integer;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' or v_comp.status<>'closed' then raise exception 'Roulette må være stengt før resultatet registreres'; end if;
  select label into v_label from public.competition_outcomes where id=p_outcome_id and event_key=p_event_key;
  if v_label not in ('Rød','Svart','Grønn') then raise exception 'Velg rød, svart eller grønn'; end if;
  insert into public.competition_results(event_key,outcome_id,placement) values(p_event_key,p_outcome_id,1);
  for v_bet in select player_id,stake,odds_snapshot from public.competition_bets where event_key=p_event_key and outcome_id=p_outcome_id loop
    v_return:=round(v_bet.stake*v_bet.odds_snapshot)::integer;
    if v_return>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_bet.player_id,v_return,left('Roulettegevinst: '||v_label,250)); end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;
revoke all on function public.admin_settle_roulette(text,uuid) from public,anon;
grant execute on function public.admin_settle_roulette(text,uuid) to authenticated;
