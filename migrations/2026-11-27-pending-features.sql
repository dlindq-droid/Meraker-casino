-- Participant weight history. Public group history is available only to
-- signed-in Meråker Casino users; each profile gets only its own records.

create table if not exists public.participant_weights(
  player_id uuid not null references public.players(id) on delete cascade,
  year smallint not null check(year in (2015,2016,2017,2019,2022,2023,2025,2026)),
  weight_kg numeric(5,1) not null check(weight_kg between 30 and 250),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key(player_id,year)
);
alter table public.participant_weights enable row level security;
revoke all on public.participant_weights from public,anon,authenticated;

create or replace function public.my_weight_history()
returns table(year smallint,weight_kg numeric)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null or public.my_player_id() is null then
    raise exception 'Logg inn først';
  end if;
  return query
    select w.year,w.weight_kg::numeric
    from public.participant_weights w
    where w.player_id=public.my_player_id()
    order by w.year;
end $$;
revoke all on function public.my_weight_history() from public,anon;
grant execute on function public.my_weight_history() to authenticated;

create or replace function public.group_weight_history()
returns table(display_name text,year smallint,weight_kg numeric)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
    select p.display_name,w.year,w.weight_kg::numeric
    from public.participant_weights w
    join public.players p on p.id=w.player_id
    where p.display_name in ('Adrian','Magnus','Andreas','Petter W','Petter S','Edvard','Bendik','Daniel')
      and p.role in ('player','admin')
    order by p.display_name,w.year;
end $$;
revoke all on function public.group_weight_history() from public,anon;
grant execute on function public.group_weight_history() to authenticated;

create or replace function public.admin_upsert_weight(p_player_id uuid,p_year smallint,p_weight_kg numeric)
returns void
language plpgsql
security definer
set search_path=public
as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_year not in (2015,2016,2017,2019,2022,2023,2025,2026) then
    raise exception 'Ugyldig måleår';
  end if;
  if p_weight_kg is null or p_weight_kg<30 or p_weight_kg>250 then
    raise exception 'Vekten må være mellom 30 og 250 kg';
  end if;
  if not exists(
    select 1 from public.players p
    where p.id=p_player_id
      and p.display_name in ('Adrian','Magnus','Andreas','Petter W','Petter S','Edvard','Bendik','Daniel')
      and p.role in ('player','admin')
  ) then raise exception 'Ukjent deltaker'; end if;
  insert into public.participant_weights(player_id,year,weight_kg,updated_by)
    values(p_player_id,p_year,round(p_weight_kg,1),auth.uid())
    on conflict(player_id,year) do update set
      weight_kg=excluded.weight_kg,updated_at=now(),updated_by=auth.uid();
end $$;
revoke all on function public.admin_upsert_weight(uuid,smallint,numeric) from public,anon;
grant execute on function public.admin_upsert_weight(uuid,smallint,numeric) to authenticated;

-- Historical measurements supplied by the organizers. Mins and former
-- participants are intentionally excluded; 2025/2026 can be entered or
-- corrected by either administrator in the app.
with supplied(display_name,year,weight_kg) as (values
  ('Daniel',2015,84.8),('Daniel',2019,89.2),('Daniel',2022,91.9),('Daniel',2023,88.0),
  ('Bendik',2015,82.6),('Bendik',2019,82.3),('Bendik',2022,81.2),('Bendik',2023,81.0),
  ('Adrian',2015,92.8),('Adrian',2019,96.0),('Adrian',2022,101.0),('Adrian',2023,100.0),
  ('Magnus',2015,111.0),('Magnus',2019,103.1),('Magnus',2022,102.2),('Magnus',2023,106.0),
  ('Petter W',2015,93.7),('Petter W',2019,88.8),('Petter W',2022,91.0),('Petter W',2023,94.0),
  ('Andreas',2015,81.9),('Andreas',2019,89.4),('Andreas',2022,89.1),('Andreas',2023,87.0),
  ('Petter S',2015,121.0),('Petter S',2019,126.0),('Petter S',2022,79.1),('Petter S',2023,79.0),
  ('Edvard',2023,92.8),('Edvard',2025,93.0)
)
insert into public.participant_weights(player_id,year,weight_kg)
select p.id,s.year,s.weight_kg from supplied s
join public.players p on p.display_name=s.display_name and p.role in ('player','admin')
on conflict(player_id,year) do nothing;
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
-- Player-to-player dice duels. Stakes are matched, with no fixed max: each
-- player can only accept a stake that fits their current coin balance.
create table if not exists public.dice_duels(
  id uuid primary key default gen_random_uuid(),
  challenger_id uuid not null references public.players(id),
  opponent_id uuid not null references public.players(id),
  stake integer not null check(stake>0),
  status text not null default 'pending' check(status in ('pending','accepted','settled','declined')),
  challenger_die_one smallint check(challenger_die_one between 1 and 6),
  challenger_die_two smallint check(challenger_die_two between 1 and 6),
  opponent_die_one smallint check(opponent_die_one between 1 and 6),
  opponent_die_two smallint check(opponent_die_two between 1 and 6),
  winner_id uuid references public.players(id),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  settled_at timestamptz,
  check(challenger_id<>opponent_id),
  check((status='settled' and challenger_die_one is not null and challenger_die_two is not null and opponent_die_one is not null and opponent_die_two is not null) or (status<>'settled' and challenger_die_one is null and challenger_die_two is null and opponent_die_one is null and opponent_die_two is null))
);
create index if not exists dice_duels_challenger_created_idx on public.dice_duels(challenger_id,created_at desc);
create index if not exists dice_duels_opponent_created_idx on public.dice_duels(opponent_id,created_at desc);
alter table public.dice_duels enable row level security;
revoke all on public.dice_duels from public,anon,authenticated;
grant select on public.dice_duels to authenticated;
drop policy if exists "duel parties or admin" on public.dice_duels;
create policy "duel parties or admin" on public.dice_duels for select to authenticated
  using(public.is_admin() or challenger_id=public.my_player_id() or opponent_id=public.my_player_id());

create or replace function public.random_dice_face()
returns smallint language plpgsql volatile security definer set search_path=public as $$
declare v_byte integer;
begin
  loop
    v_byte:=get_byte(extensions.gen_random_bytes(1),0);
    if v_byte<252 then return (v_byte%6)+1; end if;
  end loop;
end $$;
revoke all on function public.random_dice_face() from public,anon,authenticated;

create or replace function public.create_dice_duel(p_opponent uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_id uuid;
begin
  v_player:=public.my_player_id();
  if v_player is null then raise exception 'Logg inn før du utfordrer'; end if;
  if p_opponent is null or p_opponent=v_player or not exists(select 1 from public.players where id=p_opponent) then raise exception 'Velg en annen spiller'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter til innsatsen'; end if;
  insert into public.dice_duels(challenger_id,opponent_id,stake) values(v_player,p_opponent,p_stake) returning id into v_id;
  return v_id;
end $$;

create or replace function public.respond_dice_duel(p_id uuid,p_accept boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_duel public.dice_duels%rowtype; v_challenger_balance integer; v_opponent_balance integer;
begin
  v_player:=public.my_player_id();
  if v_player is null then raise exception 'Logg inn før du svarer'; end if;
  select * into v_duel from public.dice_duels where id=p_id for update;
  if v_duel.id is null or v_duel.opponent_id<>v_player or v_duel.status<>'pending' then raise exception 'Utfordringen finnes ikke eller venter ikke på deg'; end if;
  if not p_accept then update public.dice_duels set status='declined' where id=p_id; return; end if;
  perform pg_advisory_xact_lock(884291);
  select coalesce(sum(case when to_player=v_duel.challenger_id then amount when from_player=v_duel.challenger_id then -amount else 0 end),0)::integer
    into v_challenger_balance from public.ledger where to_player=v_duel.challenger_id or from_player=v_duel.challenger_id;
  select coalesce(sum(case when to_player=v_duel.opponent_id then amount when from_player=v_duel.opponent_id then -amount else 0 end),0)::integer
    into v_opponent_balance from public.ledger where to_player=v_duel.opponent_id or from_player=v_duel.opponent_id;
  if v_challenger_balance<v_duel.stake then raise exception 'Utfordreren har ikke lenger nok mynter'; end if;
  if v_opponent_balance<v_duel.stake then raise exception 'Du har ikke nok mynter til å matche innsatsen'; end if;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_duel.challenger_id,null,v_duel.stake,'Terningsduell · innsats');
  insert into public.ledger(from_player,to_player,amount,reason) values(v_duel.opponent_id,null,v_duel.stake,'Terningsduell · innsats');
  update public.dice_duels set status='accepted',accepted_at=now() where id=p_id;
end $$;

create or replace function public.roll_dice_duel(p_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_duel public.dice_duels%rowtype; v_winner uuid; v_challenger_sum integer; v_opponent_sum integer;
  v_c1 smallint; v_c2 smallint; v_o1 smallint; v_o2 smallint;
begin
  v_player:=public.my_player_id();
  select * into v_duel from public.dice_duels where id=p_id for update;
  if v_duel.id is null or v_duel.status<>'accepted' then raise exception 'Duellen er ikke klar til kast'; end if;
  if not public.is_admin() and (v_player is null or (v_player<>v_duel.challenger_id and v_player<>v_duel.opponent_id)) then raise exception 'Bare duellens spillere eller arrangørene kan kaste'; end if;
  v_c1:=public.random_dice_face(); v_c2:=public.random_dice_face();
  v_o1:=public.random_dice_face(); v_o2:=public.random_dice_face();
  v_challenger_sum:=v_c1+v_c2; v_opponent_sum:=v_o1+v_o2;
  if v_challenger_sum>v_opponent_sum then v_winner:=v_duel.challenger_id;
  elsif v_opponent_sum>v_challenger_sum then v_winner:=v_duel.opponent_id;
  else v_winner:=null;
  end if;
  if v_winner is null then
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_duel.challenger_id,v_duel.stake,'Terningsduell · innsats returnert');
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_duel.opponent_id,v_duel.stake,'Terningsduell · innsats returnert');
  else
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_winner,v_duel.stake*2,'Terningsduell · vunnet pott');
  end if;
  update public.dice_duels set status='settled',challenger_die_one=v_c1,challenger_die_two=v_c2,
    opponent_die_one=v_o1,opponent_die_two=v_o2,winner_id=v_winner,settled_at=now() where id=p_id;
end $$;

revoke all on function public.create_dice_duel(uuid,integer),public.respond_dice_duel(uuid,boolean),public.roll_dice_duel(uuid) from public,anon;
grant execute on function public.create_dice_duel(uuid,integer),public.respond_dice_duel(uuid,boolean),public.roll_dice_duel(uuid) to authenticated;
-- Private organizer tools: editable schedule, checklist, and Vandel scoring.

create table if not exists public.admin_schedule(
  id text primary key,
  day_key text not null check(day_key in ('friday','saturday')),
  time_label text not null default '',
  activity text not null,
  details text not null default '',
  sort_order integer not null default 10,
  updated_at timestamptz not null default now()
);
alter table public.admin_schedule enable row level security;
revoke all on public.admin_schedule from public,anon,authenticated;
insert into public.admin_schedule(id,day_key,time_label,activity,details,sort_order) values
('fri-001','friday','18.00–18.15','Ankomst','Innveiing og oppstart av appen.',10),
('fri-002','friday','18.15–19.15','Nachos og informasjon','Nachos og utfyllende informasjon om appen og opplegget. Spørsmål.',20),
('fri-003','friday','19.15–19.40','Hemmelig auksjon I',E'Bud på privilegier og økonomiske fordeler.\n• Utfordre en ekstra gang ×2\n• Avslå en utfordring ×2',30),
('fri-004','friday','20.00–20.45','Vandel','Egen programpost.',40),
('fri-005','friday','20.45–21.00','Pause og betting','Innsatser på kveldens konkurranser.',50),
('fri-006','friday','21.00–21.25','Ledig programpost','',60),
('fri-007','friday','21.25–21.50','Koppetårnet','Bygg det høyeste, stabile tårnet.',70),
('fri-008','friday','21.50–22.45','Jeopardy',E'Fem kategorier med fem spørsmål. Kristian er ansvarlig.\nKategorier: spill, flagg, oppgaver, AI-ansikt og geografi.\nLag på to eller tre.',80),
('fri-009','friday','22.45–23.15','Nattmarked','Dueller og veddemål.',90),
('fri-010','friday','23.15–23.30','Ledig programpost','',100),
('fri-011','friday','23.30 →','Sosial kveld','Fri disposisjon.',110),
('sat-001','saturday','09.00–09.30','Frokost og hemmelig oppdragsavsløring',E'Mulighet for roulette. Utdeling av klesklyper. Ingen offentlig rangering.\nKlesklyper: 20 mynter per klype. Straff: shot.',10),
('sat-002','saturday','09.30–10.00','Roulette og klesklyper','Betting, lån og hemmelige avtaler avklares.',20),
('sat-003','saturday','10.00–10.30','Briefing','Lagfordeling og klargjøring av uteaktivitetene.',30),
('sat-004','saturday','10.30–10.50','Ledig programpost','',40),
('sat-005','saturday','10.50–11.10','Meråker-OL','Lagøvelser fordelt på tre lag à tre personer.',50),
('sat-006','saturday','','Støvelkast','Tre kast mot en definert målsone.',60),
('sat-007','saturday','','Vedbørsen, svampstafett og beregning','Lagene flytter ti vedkubber på tid og konkurrerer om å fylle en flaske med vann ved hjelp av svamp. Betting på alle uteøvelsene?',70),
('sat-008','saturday','12.50–13.00','Risikokonvolutter','Frivillig satsing med mulighet for gevinst eller tap. Deltakerne får vite hva som står på spill.',80),
('sat-009','saturday','13.00–14.45','Badstue og lunsj','Wienerpølser med tilbehør og frivillig badstue.',90),
('sat-010','saturday','14.45–15.05','Hemmelig auksjon II','Budgivning på fordeler i kommende øvelser.',100),
('sat-011','saturday','15.05–15.30','Tidssans og Lego-kommunikasjon','Individuelle oppgaver og lagutfordring.',110),
('sat-012','saturday','15.30–16.30','Norges dummeste','Uforberedte foredrag og eliminasjonsquiz.',120),
('sat-013','saturday','16.30–17.00','Ledig programpost','',130),
('sat-014','saturday','17.00–17.45','Få de andre til å le','Roast, standup, imitasjon, videoklipp eller improvisasjon. 1–2 minutter per deltaker. Ingen fysisk kontakt.',140),
('sat-015','saturday','17.45–17.55','Reserveaktivitet','Gjennomføres dersom tiden tillater det.',150),
('sat-016','saturday','17.55–18.00','Roulette','Siste roulettemulighet før offentliggjøring av formuene.',160),
('sat-017','saturday','18.00–18.20','DEN STORE AVSLØRINGEN','Samtlige deltakeres formuer offentliggjøres, fra niende- til førsteplass.',170),
('sat-018','saturday','18.20–19.15','Middag','Lasagne med tilbehør.',180),
('sat-019','saturday','19.15–19.30','Finalemarkedet','Siste bettingrunde. Legg inn flere detaljer etter middagen.',190),
('sat-020','saturday','19.50–20.15','Ledig programpost','',200),
('sat-021','saturday','20.15–20.40','Den siste risikoen','Frivillig satsing på presisjonsoppgave.',210),
('sat-022','saturday','20.40–21.00','Sluttoppgjør og kåring','Endelig økonomisk oppgjør og kåring av julebordkongen 2026.',220),
('sat-023','saturday','21.00 →','Kongefest','Sosial kveld.',230)
on conflict(id) do nothing;

create or replace function public.admin_schedule_list()
returns table(id text,day_key text,time_label text,activity text,details text,sort_order integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select s.id,s.day_key,s.time_label,s.activity,s.details,s.sort_order from public.admin_schedule s order by s.day_key,s.sort_order,s.time_label;
end $$;
create or replace function public.admin_save_schedule_item(p_id text,p_day_key text,p_time_label text,p_activity text,p_details text,p_sort_order integer)
returns text language plpgsql security definer set search_path=public as $$
declare v_id text:=coalesce(nullif(trim(p_id),''),gen_random_uuid()::text);
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_day_key not in ('friday','saturday') then raise exception 'Velg fredag eller lørdag'; end if;
 if coalesce(trim(p_activity),'')='' or length(trim(p_activity))>160 then raise exception 'Aktiviteten må ha et navn på maks 160 tegn'; end if;
 if length(coalesce(p_time_label,''))>60 or length(coalesce(p_details,''))>2000 then raise exception 'Teksten er for lang'; end if;
 insert into public.admin_schedule(id,day_key,time_label,activity,details,sort_order,updated_at)
 values(v_id,p_day_key,coalesce(trim(p_time_label),''),trim(p_activity),coalesce(p_details,''),coalesce(p_sort_order,10),now())
 on conflict(id) do update set day_key=excluded.day_key,time_label=excluded.time_label,activity=excluded.activity,details=excluded.details,sort_order=excluded.sort_order,updated_at=now();
 return v_id;
end $$;
create or replace function public.admin_delete_schedule_item(p_id text)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 delete from public.admin_schedule where id=p_id;
 if not found then raise exception 'Fant ikke programposten'; end if;
end $$;

create table if not exists public.admin_checklist_items(
  id text primary key,category text not null check(category in ('Ta med','Gjøre')),
  task text not null,done boolean not null default false,sort_order integer not null default 10,
  updated_at timestamptz not null default now()
);
alter table public.admin_checklist_items enable row level security;
revoke all on public.admin_checklist_items from public,anon,authenticated;
insert into public.admin_checklist_items(id,category,task,sort_order) values
('bring-001','Ta med','5 ildfaste former',10),
('bring-002','Ta med','HDMI-overgang fra Mac',20),
('bring-003','Ta med','Kabelen til TV-en',30),
('bring-004','Ta med','Mobil- og Mac-ladere',40),
('bring-005','Ta med','Fyrstikker',50),
('bring-006','Ta med','Kopper, Lego, spiker, svamper, flaske og vedkubber til aktivitetene',60),
('bring-007','Ta med','Støvel, klesklyper og nødvendig utstyr til uteaktivitetene',70),
('do-001','Gjøre','Handle mat til to frokoster',10),
('do-002','Gjøre','Ordne lasagne til alle',20),
('do-003','Gjøre','Ordne nachos til alle',30),
('do-004','Gjøre','Fordele ølhentingen og avklare hvem som bruker Toll-appen',40),
('do-005','Gjøre','Legge inn siste oppgaver, odds og premier i appen',50),
('do-006','Gjøre','Fordele lag og klargjøre uteøvelsene',60),
('do-007','Gjøre','Legge inn hemmelige oppdrag og avklare belønningene',70),
('do-008','Gjøre','Kontrollere maksinnsatser og rouletteoppsett',80),
('do-009','Gjøre','Kontrollere saldoene før spillstart',90),
('do-010','Gjøre','Teste roulette og finalevisning på TV',100)
on conflict(id) do nothing;
create or replace function public.admin_checklist()
returns table(id text,category text,task text,done boolean,sort_order integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select c.id,c.category,c.task,c.done,c.sort_order from public.admin_checklist_items c order by c.category,c.sort_order,c.task;
end $$;
create or replace function public.admin_checklist_set_done(p_id text,p_done boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 update public.admin_checklist_items set done=p_done,updated_at=now() where id=p_id;
 if not found then raise exception 'Fant ikke huskepunktet'; end if;
end $$;
create or replace function public.admin_checklist_add(p_category text,p_task text)
returns text language plpgsql security definer set search_path=public as $$
declare v_id text:=gen_random_uuid()::text; v_sort integer;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_category not in ('Ta med','Gjøre') or coalesce(trim(p_task),'')='' or length(trim(p_task))>300 then raise exception 'Fyll inn kategori og et huskepunkt på maks 300 tegn'; end if;
 select coalesce(max(sort_order),0)+10 into v_sort from public.admin_checklist_items where category=p_category;
 insert into public.admin_checklist_items(id,category,task,sort_order) values(v_id,p_category,trim(p_task),v_sort);
 return v_id;
end $$;
create or replace function public.admin_checklist_delete(p_id text)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 delete from public.admin_checklist_items where id=p_id;
 if not found then raise exception 'Fant ikke huskepunktet'; end if;
end $$;

create table if not exists public.vandel_criteria(
  criterion_key text primary key,section text not null check(section in ('Pluss','Minus')),
  label text not null,note text not null default '',sort_order integer not null,point_value integer not null check(point_value in (-1,1))
);
insert into public.vandel_criteria(criterion_key,section,label,note,sort_order,point_value) values
('fartsbot','Pluss','Fartsbot','',10,1),
('briller','Pluss','Fått briller','',20,1),
('kjaereste','Pluss','Fått seg kjæreste','',30,1),
('samboer','Pluss','Fått seg samboer','',40,1),
('forlovet','Pluss','Forlovet seg','',50,1),
('bolig','Pluss','Kjøpt hus/leilighet','Ikke poeng for bolig kjøpt kun for utleie.',60,1),
('ny_bil','Pluss','Kjøpt seg ny bil','',70,1),
('elbil_bonus','Pluss','Bonus: kjøpt elbil','Ekstrapoeng ved elbil.',80,1),
('miljovalg','Pluss','Bevisst miljøvalg','',90,1),
('sex_partnere','Pluss','Sexpartnere','1 poeng per partner dersom navn kan dokumenteres.',100,1),
('roket_strengen','Pluss','Røket strengen','',110,1),
('barn','Pluss','Fått barn','1 poeng per barn.',120,1),
('hund','Pluss','Fått hund','',130,1),
('barnevogn','Pluss','Kjøpt barnevogn','',140,1),
('sykehus','Pluss','Innlagt på sykehus','',150,1),
('kateter','Pluss','Innlagt kateter','',160,1),
('parkeringsbot','Minus','Parkeringsbot','',170,-1),
('mistet_lappen','Minus','Mistet lappen','',180,-1),
('baksmell','Minus','Baksmell på skatten','',190,-1),
('skattesvindel','Minus','Svindlet på skatten','',200,-1),
('graa_harfarge','Minus','Farget håret på grunn av grå hår','',210,-1),
('katt','Minus','Fått seg katt','',220,-1),
('aksjer','Minus','Investert i aksjer','',230,-1),
('krypto','Minus','Investert i krypto','',240,-1),
('fyllearrest','Minus','Fyllearresten','',250,-1),
('brudd','Minus','Gjort det slutt med dama','',260,-1)
on conflict(criterion_key) do nothing;
alter table public.vandel_criteria enable row level security;
revoke all on public.vandel_criteria from public,anon,authenticated;
create table if not exists public.vandel_scores(
  player_id uuid not null references public.players(id) on delete cascade,
  criterion_key text not null references public.vandel_criteria(criterion_key) on delete cascade,
  points integer not null default 0,updated_at timestamptz not null default now(),updated_by uuid references auth.users(id),
  primary key(player_id,criterion_key)
);
alter table public.vandel_scores enable row level security;
revoke all on public.vandel_scores from public,anon,authenticated;
create or replace function public.admin_vandel_board()
returns table(player_id uuid,display_name text,criterion_key text,section text,criterion_label text,note text,point_value integer,points integer,total_score bigint)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query
 select p.id,p.display_name,c.criterion_key,c.section,c.label,c.note,c.point_value,coalesce(s.points,0),sum(coalesce(s.points,0)) over(partition by p.id)
 from public.players p cross join public.vandel_criteria c
 left join public.vandel_scores s on s.player_id=p.id and s.criterion_key=c.criterion_key
 where p.role in ('player','admin')
 order by sum(coalesce(s.points,0)) over(partition by p.id) desc,p.display_name,c.sort_order;
end $$;
create or replace function public.admin_adjust_vandel(p_player_id uuid,p_criterion_key text,p_delta integer)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_delta not in (-1,1) then raise exception 'Endringen må være pluss eller minus ett poeng'; end if;
 if not exists(select 1 from public.players where id=p_player_id and role in ('player','admin')) then raise exception 'Ukjent deltaker'; end if;
 if not exists(select 1 from public.vandel_criteria where criterion_key=p_criterion_key) then raise exception 'Ukjent Vandel-punkt'; end if;
 insert into public.vandel_scores(player_id,criterion_key,points,updated_by) values(p_player_id,p_criterion_key,p_delta,auth.uid())
 on conflict(player_id,criterion_key) do update set points=public.vandel_scores.points+excluded.points,updated_at=now(),updated_by=auth.uid();
end $$;

revoke all on function public.admin_schedule_list(),public.admin_save_schedule_item(text,text,text,text,text,integer),public.admin_delete_schedule_item(text),public.admin_checklist(),public.admin_checklist_set_done(text,boolean),public.admin_checklist_add(text,text),public.admin_checklist_delete(text),public.admin_vandel_board(),public.admin_adjust_vandel(uuid,text,integer) from public,anon;
grant execute on function public.admin_schedule_list(),public.admin_save_schedule_item(text,text,text,text,text,integer),public.admin_delete_schedule_item(text),public.admin_checklist(),public.admin_checklist_set_done(text,boolean),public.admin_checklist_add(text,text),public.admin_checklist_delete(text),public.admin_vandel_board(),public.admin_adjust_vandel(uuid,text,integer) to authenticated;

-- One-button event lifecycle. Configuration (competitions, odds, teams, missions,
-- auctions, schedule, checklist and weight history) survives a new start.
create table if not exists public.game_lifecycle(
  id integer primary key default 1 check(id=1),
  status text not null default 'setup' check(status in ('setup','live','finished')),
  started_at timestamptz,
  ended_at timestamptz,
  champion_id uuid references public.players(id),
  champion_name text,
  final_balance integer,
  final_standings jsonb,
  updated_at timestamptz not null default now()
);
insert into public.game_lifecycle(id,status) values(1,'setup') on conflict(id) do nothing;
alter table public.game_lifecycle enable row level security;
revoke all on public.game_lifecycle from public,anon,authenticated;

-- Closing a game records a terminal state for pending wagers and duels.
alter table public.challenge_matches drop constraint if exists challenge_matches_status_check;
alter table public.challenge_matches add constraint challenge_matches_status_check
  check(status in ('pending','accepted','waived','completed','cancelled'));
alter table public.dice_duels drop constraint if exists dice_duels_status_check;
alter table public.dice_duels add constraint dice_duels_status_check
  check(status in ('pending','accepted','settled','declined','cancelled'));

create or replace function public.game_is_live()
returns boolean language sql stable security definer set search_path=public as $$
 -- Setup is a trial period: participants can test the app before the admin
 -- start button clears all trial activity. Only a finished game is locked.
 select coalesce((select status<>'finished' from public.game_lifecycle where id=1),true)
$$;
revoke all on function public.game_is_live() from public,anon,authenticated;

create or replace function public.game_phase()
returns text language plpgsql stable security definer set search_path=public as $$
declare v_status text;
begin
 if auth.uid() is null then raise exception 'Logg inn først'; end if;
 select status into v_status from public.game_lifecycle where id=1;
 return coalesce(v_status,'setup');
end $$;

create or replace function public.admin_game_overview()
returns table(status text,started_at timestamptz,ended_at timestamptz,champion_id uuid,champion_name text,final_balance integer,final_standings jsonb)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select g.status,g.started_at,g.ended_at,g.champion_id,g.champion_name,g.final_balance,g.final_standings from public.game_lifecycle g where g.id=1;
end $$;

create or replace function public.guard_live_game_action()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(884291);
 if not public.game_is_live() then raise exception 'Spillet er ikke åpent for aktivitet nå'; end if;
 return new;
end $$;
revoke all on function public.guard_live_game_action() from public,anon,authenticated;

drop trigger if exists game_live_guard_ledger on public.ledger;
create trigger game_live_guard_ledger before insert or update on public.ledger for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_bids on public.bids;
create trigger game_live_guard_bids before insert or update on public.bids for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_contracts on public.contracts;
create trigger game_live_guard_contracts before insert or update on public.contracts for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_challenges on public.challenge_matches;
create trigger game_live_guard_challenges before insert or update on public.challenge_matches for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_dice_duels on public.dice_duels;
create trigger game_live_guard_dice_duels before insert or update on public.dice_duels for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_mission_guesses on public.secret_mission_guesses;
create trigger game_live_guard_mission_guesses before insert or update on public.secret_mission_guesses for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_competition_results on public.competition_results;
create trigger game_live_guard_competition_results before insert or update on public.competition_results for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_roulette_results on public.roulette_results;
create trigger game_live_guard_roulette_results before insert or update on public.roulette_results for each row execute function public.guard_live_game_action();

create or replace function public.admin_start_game()
returns void language plpgsql security definer set search_path=public as $$
declare v_status text;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 perform pg_advisory_xact_lock(884291);
 select status into v_status from public.game_lifecycle where id=1 for update;
 if v_status='live' then raise exception 'Spillet er allerede i gang'; end if;
 -- Set live inside this transaction so the guard allows the reset credits.
 update public.game_lifecycle set status='live',started_at=now(),ended_at=null,champion_id=null,champion_name=null,final_balance=null,final_standings=null,updated_at=now() where id=1;
 delete from public.challenge_bets where true;
 delete from public.challenge_matches where true;
 delete from public.dice_duels where true;
 delete from public.contracts where true;
 delete from public.bids where true;
 delete from public.competition_results where true;
 delete from public.competition_bets where true;
 delete from public.roulette_results where true;
 delete from public.roulette_bets where true;
 delete from public.player_privileges where true;
 delete from public.ledger where true;
 insert into public.ledger(from_player,to_player,amount,reason)
   select null,p.id,150,'Startsaldo · spillstart' from public.players p where p.role in ('player','admin');
 update public.competitions set status='draft',roulette_round_number=1 where true;
 update public.auction_lots set status='draft',winner_id=null,winning_bid=null where true;
 update public.secret_missions set completed=false,award_coins=0,awarded_at=null where true;
 delete from public.secret_mission_guesses where true;
 update public.secret_mission_config set guessing_open=false where id=1;
 update public.game_settings set revealed=false,reveal_count=0 where id=1;
 delete from public.vandel_scores where true;
 update public.award_visibility set is_open=false,updated_at=now() where award_key='king';
end $$;

create or replace function public.admin_end_game()
returns void language plpgsql security definer set search_path=public as $$
declare v_status text; v_standings jsonb; v_champion uuid; v_name text; v_balance integer;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 perform pg_advisory_xact_lock(884291);
 select status into v_status from public.game_lifecycle where id=1 for update;
 if v_status<>'live' then raise exception 'Bare et aktivt spill kan avsluttes'; end if;
 -- Return stakes from any unplayed ordinary competition.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.player_id,sum(b.stake)::integer,'Innsats refundert · spillet ble avsluttet'
 from public.competition_bets b where not exists(select 1 from public.competition_results r where r.event_key=b.event_key)
 group by b.player_id having sum(b.stake)>0;
 delete from public.competition_bets b where not exists(select 1 from public.competition_results r where r.event_key=b.event_key);
 -- Return roulette stakes from rounds that have no recorded result.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.player_id,sum(b.stake)::integer,'Roulette-innsats refundert · spillet ble avsluttet'
 from public.roulette_bets b where not exists(select 1 from public.roulette_results r where r.event_key=b.event_key and r.round_number=b.round_number)
 group by b.player_id having sum(b.stake)>0;
 delete from public.roulette_bets b where not exists(select 1 from public.roulette_results r where r.event_key=b.event_key and r.round_number=b.round_number);
 -- Return unresolved challenge stakes and side bets.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,m.challenger_id,m.offered_stake,'Challenge-innsats refundert · spillet ble avsluttet'
 from public.challenge_matches m where m.status='pending' and m.offered_stake>0;
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,p.player_id,m.matched_stake,'Challenge-innsats refundert · spillet ble avsluttet'
 from public.challenge_matches m cross join lateral (values(m.challenger_id),(m.opponent_id)) p(player_id)
 where m.status='accepted' and m.matched_stake>0;
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.bettor_id,b.stake,'Challenge-sidebet refundert · spillet ble avsluttet'
 from public.challenge_bets b join public.challenge_matches m on m.id=b.challenge_id
 where m.status='accepted' and not b.settled;
 update public.challenge_bets b set settled=true where not b.settled and exists(select 1 from public.challenge_matches m where m.id=b.challenge_id and m.status='accepted');
 update public.challenge_matches set status='cancelled' where status in ('pending','accepted');
 -- Pending dice challenges have no locked coins; accepted but unrolled duels are refunded.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,p.player_id,d.stake,'Terningsduell refundert · spillet ble avsluttet'
 from public.dice_duels d cross join lateral (values(d.challenger_id),(d.opponent_id)) p(player_id)
 where d.status='accepted';
 update public.dice_duels set status='cancelled' where status in ('pending','accepted');
 update public.contracts set status='broken' where status in ('proposed','accepted');
 delete from public.bids where true;
 update public.auction_lots set status='closed' where status='open';
 update public.competitions set status='closed' where status='open';
 update public.challenge_activities set is_active=false,updated_at=now() where true;
 update public.secret_mission_config set guessing_open=false where id=1;
 -- Freeze the final table to regular participants; administrators can show it on the finale screen.
 with balances as (
   select p.id,p.display_name,coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::integer balance
   from public.players p left join public.ledger l on l.to_player=p.id or l.from_player=p.id
   where p.role='player' group by p.id,p.display_name
 ), ranked as (
   select b.*,rank() over(order by b.balance desc) place from balances b
 )
 select jsonb_agg(jsonb_build_object('place',r.place,'player_id',r.id,'display_name',r.display_name,'balance',r.balance) order by r.place,r.display_name),
   (array_agg(r.id order by r.place,r.display_name))[1],
   string_agg(r.display_name,', ' order by r.display_name) filter(where r.place=1),
   max(r.balance) filter(where r.place=1)
 into v_standings,v_champion,v_name,v_balance from ranked r;
 if v_champion is null then raise exception 'Fant ingen spillere å kåre'; end if;
 update public.game_settings set revealed=false,reveal_count=0 where id=1;
 -- The crown is recorded at the finale; whether players can see its leader
 -- remains controlled by the existing per-award visibility switch.
 update public.game_lifecycle set status='finished',ended_at=now(),champion_id=v_champion,champion_name=v_name,final_balance=v_balance,final_standings=v_standings,updated_at=now() where id=1;
end $$;

revoke all on function public.game_phase(),public.admin_game_overview(),public.admin_start_game(),public.admin_end_game() from public,anon,authenticated;
grant execute on function public.game_phase(),public.admin_game_overview(),public.admin_start_game(),public.admin_end_game() to authenticated;
