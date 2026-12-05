-- Organizer-managed challenge activities and wagers; existing history/balances stay intact.
alter table public.challenge_matches
  add column if not exists offered_stake integer not null default 0 check(offered_stake>=0),
  add column if not exists matched_stake integer not null default 0 check(matched_stake>=0);
alter table public.challenge_matches drop constraint if exists challenge_matches_activity_check;

create table if not exists public.challenge_activities(
  activity text primary key check(length(trim(activity)) between 1 and 100),
  is_active boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.challenge_activities(activity) values
 ('Beerpong'),('Kast nærmest streken (førstemann til 3 poeng)') on conflict(activity) do nothing;
alter table public.challenge_activities enable row level security;
revoke all on public.challenge_activities from public,anon,authenticated;
grant select on public.challenge_activities to authenticated;
drop policy if exists "challenge activities visible to signed-in users" on public.challenge_activities;
create policy "challenge activities visible to signed-in users" on public.challenge_activities for select to authenticated using(true);

create table if not exists public.challenge_settings(
  id integer primary key default 1 check(id=1),
  bet_limit integer not null default 20 check(bet_limit between 1 and 10000),
  updated_at timestamptz not null default now()
);
insert into public.challenge_settings(id,bet_limit) values(1,20) on conflict(id) do nothing;
alter table public.challenge_settings enable row level security;
revoke all on public.challenge_settings from public,anon,authenticated;
grant select on public.challenge_settings to authenticated;
drop policy if exists "challenge settings visible to signed-in users" on public.challenge_settings;
create policy "challenge settings visible to signed-in users" on public.challenge_settings for select to authenticated using(true);

create table if not exists public.challenge_bets(
  id uuid primary key default gen_random_uuid(), challenge_id uuid not null references public.challenge_matches(id) on delete cascade,
  bettor_id uuid not null references public.players(id), outcome_player_id uuid not null references public.players(id),
  stake integer not null check(stake>0), odds_snapshot numeric(5,2) not null default 2.00 check(odds_snapshot=2.00),
  settled boolean not null default false, created_at timestamptz not null default now(), unique(challenge_id,bettor_id)
);
alter table public.challenge_bets enable row level security;
revoke all on public.challenge_bets from public,anon,authenticated;
grant select on public.challenge_bets to authenticated;
drop policy if exists "own challenge bets or admin" on public.challenge_bets;
create policy "own challenge bets or admin" on public.challenge_bets for select to authenticated using(bettor_id=public.my_player_id() or public.is_admin());
drop policy if exists "challenge parties or admin" on public.challenge_matches;
drop policy if exists "challenge matches visible to signed-in users" on public.challenge_matches;
create policy "challenge matches visible to signed-in users" on public.challenge_matches for select to authenticated using(true);

create or replace function public.admin_set_challenge_activity(p_activity text,p_active boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if coalesce(trim(p_activity),'')='' or length(trim(p_activity))>100 then raise exception 'Aktivitetsnavnet må være 1–100 tegn'; end if;
 if p_active then
  insert into public.challenge_activities(activity,is_active,updated_at) values(trim(p_activity),true,now())
   on conflict(activity) do update set is_active=true,updated_at=now();
 else
  update public.challenge_activities set is_active=false,updated_at=now() where activity=trim(p_activity);
  if not found then raise exception 'Fant ikke aktiviteten'; end if;
 end if;
end $$;
create or replace function public.admin_set_challenge_bet_limit(p_limit integer)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_limit is null or p_limit<1 or p_limit>10000 then raise exception 'Maksinnsatsen må være mellom 1 og 10 000 mynter'; end if;
 update public.challenge_settings set bet_limit=p_limit,updated_at=now() where id=1;
end $$;

create or replace function public.create_challenge_with_stake(p_opponent uuid,p_activity text,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_used boolean; v_priv uuid; v_id uuid; v_balance integer;
begin
 v_player:=public.my_player_id();
 if v_player is null then raise exception 'Logg inn først'; end if;
 if p_opponent=v_player or not exists(select 1 from public.players where id=p_opponent and role in ('player','admin')) then raise exception 'Velg en annen deltaker'; end if;
 if not exists(select 1 from public.challenge_activities where activity=p_activity and is_active) then raise exception 'Denne utfordringen er ikke tilgjengelig'; end if;
 if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
 perform pg_advisory_xact_lock(hashtextextended(least(v_player::text,p_opponent::text)||':'||greatest(v_player::text,p_opponent::text),0));
 if exists(select 1 from public.challenge_matches where status in ('pending','accepted') and least(challenger_id,opponent_id)=least(v_player,p_opponent) and greatest(challenger_id,opponent_id)=greatest(v_player,p_opponent)) then raise exception 'Dere har allerede en utfordring under behandling'; end if;
 select exists(select 1 from public.challenge_matches where extra_privilege_id is null and least(challenger_id,opponent_id)=least(v_player,p_opponent) and greatest(challenger_id,opponent_id)=greatest(v_player,p_opponent)) into v_used;
 if v_used then
  select id into v_priv from public.player_privileges where player_id=v_player and privilege='extra_challenge' and used_at is null order by created_at limit 1 for update;
  if v_priv is null then raise exception 'Dette spillerparet har allerede utfordret hverandre. Vinn en ekstra utfordring på auksjon først.'; end if;
  update public.player_privileges set used_at=now() where id=v_priv;
 end if;
 v_balance:=public.player_balance(v_player);
 if p_stake>floor(v_balance*0.5) then raise exception 'Innsatsen kan være maks halvparten av saldoen din (% mynter)',floor(v_balance*0.5); end if;
 insert into public.challenge_matches(challenger_id,opponent_id,activity,extra_privilege_id,offered_stake)
 values(v_player,p_opponent,p_activity,v_priv,p_stake) returning id into v_id;
 insert into public.ledger(from_player,to_player,amount,reason) values(v_player,null,p_stake,left('Challenge · innsats låst: '||p_activity,250));
 return v_id;
end $$;
-- Compatibility for clients that still send the old two-argument call.
create or replace function public.create_challenge(p_opponent uuid,p_activity text)
returns uuid language plpgsql security definer set search_path=public as $$
begin return public.create_challenge_with_stake(p_opponent,p_activity,20); end $$;

create or replace function public.respond_to_challenge(p_id uuid,p_accept boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_priv uuid; v_match integer; v_challenge public.challenge_matches%rowtype;
begin
 v_player:=public.my_player_id(); if v_player is null then raise exception 'Logg inn først'; end if;
 select * into v_challenge from public.challenge_matches where id=p_id and opponent_id=v_player and status='pending' for update;
 if v_challenge.id is null then raise exception 'Utfordringen kan ikke endres'; end if;
 if p_accept then
  v_match:=least(v_challenge.offered_stake,public.player_balance(v_player));
  if v_match<1 then raise exception 'Du trenger minst én mynt for å godta utfordringen'; end if;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_player,null,v_match,left('Challenge · innsats låst: '||v_challenge.activity,250));
  if v_match<v_challenge.offered_stake then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_challenge.challenger_id,v_challenge.offered_stake-v_match,'Challenge · ubrukt innsats refundert'); end if;
  update public.challenge_matches set status='accepted',matched_stake=v_match where id=p_id;
 else
  select id into v_priv from public.player_privileges where player_id=v_player and privilege='decline_challenge' and used_at is null order by created_at limit 1 for update;
  if v_priv is null then raise exception 'Du trenger et fritak fra auksjonen for å avslå'; end if;
  update public.challenge_matches set status='waived' where id=p_id;
  update public.player_privileges set used_at=now() where id=v_priv;
  insert into public.ledger(from_player,to_player,amount,reason) values(null,v_challenge.challenger_id,v_challenge.offered_stake,'Challenge · innsats refundert etter avslag');
 end if;
end $$;

create or replace function public.place_challenge_bet(p_challenge_id uuid,p_outcome_player uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_match public.challenge_matches%rowtype; v_limit integer; v_bet uuid;
begin
 v_player:=public.my_player_id(); if v_player is null then raise exception 'Logg inn først'; end if;
 if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst én mynt'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_challenge_id::text||':'||v_player::text,0));
 select * into v_match from public.challenge_matches where id=p_challenge_id and status='accepted' for update;
 if v_match.id is null then raise exception 'Denne utfordringen er ikke åpen for betting'; end if;
 if v_player in (v_match.challenger_id,v_match.opponent_id) then raise exception 'Du kan ikke bette på din egen utfordring'; end if;
 if p_outcome_player not in (v_match.challenger_id,v_match.opponent_id) then raise exception 'Velg en av deltakerne i utfordringen'; end if;
 select bet_limit into v_limit from public.challenge_settings where id=1;
 if p_stake>coalesce(v_limit,20) then raise exception 'Maksinnsats på denne utfordringen er % mynter',coalesce(v_limit,20); end if;
 if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter på saldoen'; end if;
 insert into public.challenge_bets(challenge_id,bettor_id,outcome_player_id,stake) values(p_challenge_id,v_player,p_outcome_player,p_stake) returning id into v_bet;
 insert into public.ledger(from_player,to_player,amount,reason) values(v_player,null,p_stake,left('Challenge sidebet · '||v_match.activity,250));
 return v_bet;
end $$;

create or replace function public.admin_settle_challenge(p_id uuid,p_winner uuid,p_reward integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_challenge public.challenge_matches%rowtype; v_bet public.challenge_bets%rowtype;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_reward<0 then raise exception 'Premien kan ikke være negativ'; end if;
 select * into v_challenge from public.challenge_matches where id=p_id and status='accepted' for update;
 if v_challenge.id is null or p_winner not in (v_challenge.challenger_id,v_challenge.opponent_id) then raise exception 'Ugyldig utfordring eller vinner'; end if;
 if v_challenge.matched_stake>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,p_winner,v_challenge.matched_stake*2,left('Challenge · duellpott: '||v_challenge.activity,250)); end if;
 if p_reward>0 then insert into public.ledger(from_player,to_player,amount,reason) values(null,p_winner,p_reward,left('Challenge · ekstrapremie: '||v_challenge.activity,250)); end if;
 for v_bet in select * from public.challenge_bets where challenge_id=p_id and not settled for update loop
  if v_bet.outcome_player_id=p_winner then insert into public.ledger(from_player,to_player,amount,reason) values(null,v_bet.bettor_id,v_bet.stake*2,left('Challenge sidebet vunnet · '||v_challenge.activity,250)); end if;
  update public.challenge_bets set settled=true where id=v_bet.id;
 end loop;
 update public.challenge_matches set status='completed',winner_id=p_winner,reward_coins=p_reward,settled_at=now() where id=p_id;
end $$;

revoke all on function public.admin_set_challenge_activity(text,boolean),public.admin_set_challenge_bet_limit(integer),public.create_challenge_with_stake(uuid,text,integer),public.place_challenge_bet(uuid,uuid,integer),public.create_challenge(uuid,text),public.respond_to_challenge(uuid,boolean),public.admin_settle_challenge(uuid,uuid,integer) from public,anon;
grant execute on function public.admin_set_challenge_activity(text,boolean),public.admin_set_challenge_bet_limit(integer),public.create_challenge_with_stake(uuid,text,integer),public.place_challenge_bet(uuid,uuid,integer),public.create_challenge(uuid,text),public.respond_to_challenge(uuid,boolean),public.admin_settle_challenge(uuid,uuid,integer) to authenticated;
