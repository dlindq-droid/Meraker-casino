-- Draft migration for Meråker Casino betting and event awards.
-- Review before applying. This file has NOT been run against Supabase.
-- Existing player balances are deliberately left unchanged. New player accounts
-- created with admin_add_player() receive 150 play coins.

create table if not exists public.competitions (
  event_key text primary key,
  sort_order smallint not null unique,
  title text not null,
  kind text not null check (kind in ('individual','team','duel','roulette','bank')),
  description text not null default '',
  status text not null default 'draft' check (status in ('draft','open','closed','settled')),
  first_place_coins integer not null default 0 check (first_place_coins >= 0),
  second_place_coins integer not null default 0 check (second_place_coins >= 0),
  third_place_coins integer not null default 0 check (third_place_coins >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.competition_outcomes (
  id uuid primary key default gen_random_uuid(),
  event_key text not null references public.competitions(event_key) on delete cascade,
  label text not null,
  odds numeric(8,2) check (odds is null or odds > 1.00),
  sort_order smallint not null default 1,
  unique(event_key,label),
  unique(event_key,sort_order)
);

create table if not exists public.competition_team_members (
  event_key text not null references public.competitions(event_key) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  team_label text not null check (team_label in ('Lag 1','Lag 2','Lag 3')),
  primary key(event_key,player_id)
);

create table if not exists public.competition_bets (
  id uuid primary key default gen_random_uuid(),
  event_key text not null references public.competitions(event_key),
  player_id uuid not null references public.players(id),
  outcome_id uuid not null references public.competition_outcomes(id),
  stake smallint not null check (stake between 1 and 20),
  odds_snapshot numeric(8,2) not null check (odds_snapshot > 1.00),
  created_at timestamptz not null default now()
);
create index if not exists competition_bets_event_player_idx
  on public.competition_bets(event_key,player_id);

create table if not exists public.competition_results (
  event_key text not null references public.competitions(event_key),
  outcome_id uuid not null references public.competition_outcomes(id),
  placement smallint not null check (placement between 1 and 3),
  primary key(event_key,outcome_id),
  unique(event_key,placement)
);

-- Participant PINs are stored only as bcrypt hashes. Failed attempts are
-- throttled per player because a four-digit code has a small search space.
create table if not exists public.player_pins (
  player_id uuid primary key references public.players(id) on delete cascade,
  pin_hash text not null,
  updated_at timestamptz not null default now()
);
create table if not exists public.player_pin_attempts (
  player_id uuid primary key references public.players(id) on delete cascade,
  failures smallint not null default 0 check(failures between 0 and 5),
  locked_until timestamptz
);
create unique index if not exists players_display_name_lower_idx
  on public.players(lower(display_name));

alter table public.competitions enable row level security;
alter table public.competition_outcomes enable row level security;
alter table public.competition_team_members enable row level security;
alter table public.competition_bets enable row level security;
alter table public.competition_results enable row level security;
alter table public.player_pins enable row level security;
alter table public.player_pin_attempts enable row level security;
revoke all on public.player_pins,public.player_pin_attempts from public,anon,authenticated;

create or replace function public.can_read_competition_event(p_event_key text)
returns boolean language sql stable security definer set search_path=public as $$
  select public.is_admin() or exists(
    select 1 from public.competitions c
    where c.event_key=p_event_key and c.status<>'draft'
  )
$$;
revoke all on function public.can_read_competition_event(text) from public,anon;
grant execute on function public.can_read_competition_event(text) to authenticated;
create or replace function public.can_read_competition_result(p_event_key text)
returns boolean language sql stable security definer set search_path=public as $$
  select public.is_admin() or exists(
    select 1 from public.competitions c
    where c.event_key=p_event_key and c.status='settled'
  )
$$;
revoke all on function public.can_read_competition_result(text) from public,anon;
grant execute on function public.can_read_competition_result(text) to authenticated;

revoke all on public.competitions, public.competition_outcomes,
  public.competition_team_members, public.competition_bets,
  public.competition_results from public, anon, authenticated;

grant select on public.competition_outcomes, public.competition_team_members,
  public.competition_bets to authenticated;
grant select on public.competition_results to authenticated;

drop policy if exists "published competition outcomes" on public.competition_outcomes;
create policy "published competition outcomes" on public.competition_outcomes
  for select to authenticated using (public.can_read_competition_event(event_key));

drop policy if exists "published competition teams" on public.competition_team_members;
create policy "published competition teams" on public.competition_team_members
  for select to authenticated using (public.can_read_competition_event(event_key));

drop policy if exists "own bets or admin" on public.competition_bets;
create policy "own bets or admin" on public.competition_bets
  for select to authenticated using (
    public.is_admin() or player_id=public.my_player_id()
  );

drop policy if exists "settled results or admin" on public.competition_results;
create policy "settled results or admin" on public.competition_results
  for select to authenticated using (public.can_read_competition_result(event_key));

create or replace function public.login_player_with_pin(p_display_name text,p_pin text)
returns boolean language plpgsql security definer set search_path=public,extensions as $$
declare v_player uuid; v_bound_user uuid; v_hash text; v_failures smallint:=0; v_locked_until timestamptz;
begin
  if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or coalesce(p_pin,'') !~ '^[0-9]{4}$' then return false; end if;
  select p.id,p.user_id,pn.pin_hash into v_player,v_bound_user,v_hash
    from public.players p left join public.player_pins pn on pn.player_id=p.id
    where p.role='player' and p.display_name=trim(p_display_name)
    for update of p;
  if v_player is null or v_hash is null then return false; end if;
  select failures,locked_until into v_failures,v_locked_until
    from public.player_pin_attempts where player_id=v_player for update;
  if v_locked_until is not null and v_locked_until>now() then return false; end if;
  if crypt(p_pin,v_hash)<>v_hash then
    insert into public.player_pin_attempts(player_id,failures,locked_until)
      values(v_player,1,null)
      on conflict(player_id) do update set
        failures=case when player_pin_attempts.locked_until is not null and player_pin_attempts.locked_until<=now() then 1 else least(player_pin_attempts.failures+1,5) end,
        locked_until=case when player_pin_attempts.locked_until is not null and player_pin_attempts.locked_until<=now() then null when player_pin_attempts.failures+1>=5 then now()+interval '10 minutes' else player_pin_attempts.locked_until end;
    return false;
  end if;
  if v_bound_user is not null and v_bound_user<>auth.uid() then return false; end if;
  delete from public.player_pin_attempts where player_id=v_player;
  update public.players set user_id=auth.uid() where id=v_player;
  return found;
end $$;

create or replace function public.admin_set_player_pin(p_player_id uuid,p_pin text)
returns void language plpgsql security definer set search_path=public,extensions as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if coalesce(p_pin,'') !~ '^[0-9]{4}$' then raise exception 'PIN må være fire sifre'; end if;
  if not exists(select 1 from public.players where id=p_player_id and role='player') then raise exception 'Ukjent deltaker'; end if;
  insert into public.player_pins(player_id,pin_hash)
    values(p_player_id,crypt(p_pin,gen_salt('bf',10)))
    on conflict(player_id) do update set pin_hash=excluded.pin_hash,updated_at=now();
  delete from public.player_pin_attempts where player_id=p_player_id;
end $$;

create or replace function public.admin_reset_player_login(p_player_id uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  update public.players set user_id=null where id=p_player_id and role='player';
  if not found then raise exception 'Ukjent deltaker'; end if;
end $$;

-- Email-based account claiming remains reserved for administrator accounts.
create or replace function public.claim_account() returns void
language plpgsql security definer set search_path=public as $$
declare v_email text; v_id uuid;
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  select lower(email) into v_email from auth.users where id=auth.uid();
  select id into v_id from public.players where lower(email)=v_email and role='admin';
  if v_id is null then raise exception 'E-postadressen er ikke registrert som administrator'; end if;
  update public.players set user_id=auth.uid() where id=v_id and (user_id is null or user_id=auth.uid());
  if not found then raise exception 'Administrator-kontoen er allerede knyttet til en annen bruker'; end if;
end $$;

revoke all on function public.login_player_with_pin(text,text) from public,anon;
revoke all on function public.admin_set_player_pin(uuid,text) from public,anon;
revoke all on function public.admin_reset_player_login(uuid) from public,anon;
revoke all on function public.claim_account() from public,anon;
grant execute on function public.login_player_with_pin(text,text) to authenticated;
grant execute on function public.admin_set_player_pin(uuid,text) to authenticated;
grant execute on function public.admin_reset_player_login(uuid) to authenticated;
grant execute on function public.claim_account() to authenticated;

create or replace function public.list_competitions()
returns table(
  event_key text, sort_order smallint, title text, kind text, status text,
  description text, first_place_coins integer, second_place_coins integer,
  third_place_coins integer
)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
    select c.event_key,c.sort_order,c.title,c.kind,c.status,
      case when public.is_admin() or c.status <> 'draft' then c.description else null end,
      case when public.is_admin() or c.status <> 'draft' then c.first_place_coins else null end,
      case when public.is_admin() or c.status <> 'draft' then c.second_place_coins else null end,
      case when public.is_admin() or c.status <> 'draft' then c.third_place_coins else null end
    from public.competitions c order by c.sort_order;
end $$;

create or replace function public.admin_update_competition_details(
  p_event_key text, p_description text,
  p_first integer, p_second integer, p_third integer
) returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if least(p_first,p_second,p_third)<0 then raise exception 'Premier kan ikke være negative'; end if;
  update public.competitions set
    description=left(trim(coalesce(p_description,'')),2000),
    first_place_coins=p_first,second_place_coins=p_second,third_place_coins=p_third
  where event_key=p_event_key and status='draft';
  if not found then raise exception 'Oppgaven finnes ikke, eller oppsettet er låst'; end if;
end $$;

create or replace function public.admin_set_competition_odds(
  p_event_key text, p_outcomes jsonb
) returns void language plpgsql security definer set search_path=public as $$
declare v_item jsonb; v_label text; v_odds numeric; v_count integer:=0;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and status='draft') then
    raise exception 'Odds kan bare endres før betting åpner';
  end if;
  if jsonb_typeof(p_outcomes)<>'array' then raise exception 'Ugyldig oddsoppsett'; end if;
  for v_item in select value from jsonb_array_elements(p_outcomes) loop
    v_label:=left(trim(v_item->>'label'),100);
    v_odds:=nullif(v_item->>'odds','')::numeric;
    if v_odds is not null and v_odds<=1.00 then raise exception 'Odds må være høyere enn 1,00'; end if;
    update public.competition_outcomes set odds=v_odds
      where event_key=p_event_key and label=v_label;
    if not found then raise exception 'Ukjent utfall: %',v_label; end if;
    v_count:=v_count+1;
  end loop;
  if v_count<>(select count(*) from public.competition_outcomes where event_key=p_event_key) then
    raise exception 'Oppgi odds for alle utfallene';
  end if;
end $$;

create or replace function public.admin_assign_competition_team(
  p_event_key text, p_player_id uuid, p_team_label text
) returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_team_label is not null and p_team_label not in ('Lag 1','Lag 2','Lag 3') then raise exception 'Ukjent lag'; end if;
  if not exists(select 1 from public.competitions where event_key=p_event_key and kind='team' and status='draft') then
    raise exception 'Lag kan bare settes før betting åpner';
  end if;
  if not exists(select 1 from public.players where id=p_player_id and role='player') then raise exception 'Ukjent deltaker'; end if;
  if p_team_label is null then
    delete from public.competition_team_members where event_key=p_event_key and player_id=p_player_id;
    return;
  end if;
  insert into public.competition_team_members(event_key,player_id,team_label)
    values(p_event_key,p_player_id,p_team_label)
    on conflict(event_key,player_id) do update set team_label=excluded.team_label;
end $$;

create or replace function public.admin_set_competition_teams(
  p_event_key text, p_assignments jsonb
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
    if not exists(select 1 from public.players where id=v_player and role='player') then raise exception 'Ukjent deltaker'; end if;
    insert into public.competition_team_members(event_key,player_id,team_label)
      values(p_event_key,v_player,v_team);
  end loop;
end $$;

create or replace function public.admin_set_competition_state(
  p_event_key text, p_open boolean
) returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype;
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
    if v_comp.kind='team' and
       (select count(*) from public.competition_team_members where event_key=p_event_key)<>
       (select count(*) from public.players where role='player') then
      raise exception 'Sett alle deltakerne på et lag før åpning';
    end if;
    update public.competitions set status='open' where event_key=p_event_key;
  else
    if v_comp.status<>'open' then raise exception 'Bettingen er ikke åpen'; end if;
    update public.competitions set status='closed' where event_key=p_event_key;
  end if;
end $$;

create or replace function public.place_competition_bet(
  p_event_key text, p_outcome_id uuid, p_stake integer
) returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_odds numeric; v_title text; v_bet uuid; v_used integer;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan bette'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_event_key||':'||v_player::text,0));
  select c.title into v_title from public.competitions c
    where c.event_key=p_event_key and c.status='open' for update;
  if v_title is null then raise exception 'Bettingen er stengt'; end if;
  select o.odds into v_odds from public.competition_outcomes o
    where o.id=p_outcome_id and o.event_key=p_event_key;
  if v_odds is null then raise exception 'Ugyldig utfall eller odds'; end if;
  select coalesce(sum(b.stake),0)::integer into v_used from public.competition_bets b
    where b.event_key=p_event_key and b.player_id=v_player;
  if v_used+p_stake>20 then raise exception 'Maks 20 mynter totalt per deltaker per oppgave'; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter på saldoen'; end if;
  insert into public.competition_bets(event_key,player_id,outcome_id,stake,odds_snapshot)
    values(p_event_key,v_player,p_outcome_id,p_stake,v_odds) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason)
    values(v_player,null,p_stake,left('Betting: '||v_title,250));
  return v_bet;
end $$;

create or replace function public.public_competition_bet_totals()
returns table(event_key text,outcome_id uuid,total_stake integer,bet_count integer)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
    select b.event_key,b.outcome_id,sum(b.stake)::integer,count(*)::integer
    from public.competition_bets b join public.competitions c using(event_key)
    where c.status in ('closed','settled')
    group by b.event_key,b.outcome_id;
end $$;

create or replace function public.admin_settle_competition(
  p_event_key text, p_results jsonb
) returns void language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype; v_item jsonb; v_outcome uuid; v_place integer;
  v_label text; v_award integer; v_player uuid; v_expected integer:=0; v_seen integer:=0;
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
      for v_player in select player_id from public.competition_team_members where event_key=p_event_key and team_label=v_label loop
        if v_award>0 then
          insert into public.ledger(from_player,to_player,amount,reason)
            values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250));
        end if;
      end loop;
      if v_award>0 and not exists(select 1 from public.competition_team_members where event_key=p_event_key and team_label=v_label) then
        raise exception 'Ingen spillere er satt på %',v_label;
      end if;
    elsif v_comp.kind='individual' then
      select id into v_player from public.players where role='player' and display_name=v_label;
      if v_player is null then raise exception 'Deltaker ikke funnet for utfallet %',v_label; end if;
      if v_award>0 then
        insert into public.ledger(from_player,to_player,amount,reason)
          values(null,v_player,v_award,left(v_comp.title||' · '||v_place||'. plass',250));
      end if;
    end if;
  end loop;

  for v_bet in
    select b.player_id,b.stake,b.odds_snapshot from public.competition_bets b
      join public.competition_results r on r.event_key=b.event_key and r.outcome_id=b.outcome_id
      where b.event_key=p_event_key and r.placement=1
  loop
    v_return:=round(v_bet.stake*v_bet.odds_snapshot)::integer;
    if v_return>0 then
      insert into public.ledger(from_player,to_player,amount,reason)
        values(null,v_bet.player_id,v_return,left('Bettinggevinst: '||v_comp.title,250));
    end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;

-- Make new participant accounts start with 150 play coins; admin accounts do not
-- receive a player balance and remain outside the public roster.
create or replace function public.admin_add_player(
  p_email text,p_name text,p_role text default 'player',p_team text default null
) returns uuid language plpgsql security definer set search_path=public as $$
declare v_id uuid;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_role not in ('admin','player') then raise exception 'Ugyldig rolle'; end if;
  if p_team is not null and p_team not in ('A','B','C') then raise exception 'Ugyldig lag'; end if;
  if trim(p_name)='' then raise exception 'Navn mangler'; end if;
  if p_role='admin' and position('@' in coalesce(p_email,''))=0 then raise exception 'Administrator må ha e-postadresse'; end if;
  if p_role='player' and position('@' in coalesce(p_email,''))=0 then
    p_email:=lower(regexp_replace(trim(p_name),'[^a-zA-Z0-9]+','-','g'))||'-'||replace(gen_random_uuid()::text,'-','')||'@players.meraker.local';
  end if;
  insert into public.players(email,display_name,role,team)
    values(lower(trim(p_email)),trim(p_name),p_role,p_team) returning id into v_id;
  if p_role='player' then
    insert into public.ledger(from_player,to_player,amount,reason)
      values(null,v_id,150,'Startkapital');
  end if;
  return v_id;
end $$;

-- Seed the eight known participants once. Stable private placeholder emails
-- satisfy the base players table; participants sign in with name and PIN.
with added_players as (
  insert into public.players(email,display_name,role) values
    ('adrian@players.meraker.local','Adrian','player'),
    ('magnus@players.meraker.local','Magnus','player'),
    ('andreas@players.meraker.local','Andreas','player'),
    ('petter-w@players.meraker.local','Petter W','player'),
    ('petter-s@players.meraker.local','Petter S','player'),
    ('edvard@players.meraker.local','Edvard','player'),
    ('bendik@players.meraker.local','Bendik','player')
  on conflict(email) do nothing returning id
)
insert into public.ledger(from_player,to_player,amount,reason)
select null,id,150,'Startkapital' from added_players;

-- Play-money bank loans and awards may put the bank below zero.
create or replace function public.admin_transfer(
  p_from uuid,p_to uuid,p_amount integer,p_reason text
) returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_amount is null or p_amount<=0 or p_from is not distinct from p_to then raise exception 'Ugyldig overføring'; end if;
  perform pg_advisory_xact_lock(884291);
  if p_from is not null and public.player_balance(p_from)<p_amount then
    raise exception 'Avsender har ikke nok mynter';
  end if;
  if p_to is not null and not exists(select 1 from public.players where id=p_to and role='player') then
    raise exception 'Ukjent mottaker';
  end if;
  insert into public.ledger(from_player,to_player,amount,reason)
    values(p_from,p_to,p_amount,left(coalesce(nullif(trim(p_reason),''),'Overføring'),250));
end $$;

create or replace function public.admin_reveal(p_count integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_total integer;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select count(*) into v_total from public.players where role='player';
  if p_count is null or p_count<0 or p_count>v_total then raise exception 'Ugyldig antall plasser'; end if;
  update public.game_settings set revealed=(p_count>0),reveal_count=p_count where id=1;
end $$;

revoke all on function public.list_competitions() from public,anon;
revoke all on function public.admin_update_competition_details(text,text,integer,integer,integer) from public,anon;
revoke all on function public.admin_set_competition_odds(text,jsonb) from public,anon;
revoke all on function public.admin_assign_competition_team(text,uuid,text) from public,anon;
revoke all on function public.admin_set_competition_teams(text,jsonb) from public,anon;
revoke all on function public.admin_set_competition_state(text,boolean) from public,anon;
revoke all on function public.place_competition_bet(text,uuid,integer) from public,anon;
revoke all on function public.public_competition_bet_totals() from public,anon;
revoke all on function public.admin_settle_competition(text,jsonb) from public,anon;
revoke all on function public.admin_add_player(text,text,text,text) from public,anon;
revoke all on function public.admin_transfer(uuid,uuid,integer,text) from public,anon;
revoke all on function public.admin_reveal(integer) from public,anon;
grant execute on function public.list_competitions() to authenticated;
grant execute on function public.admin_update_competition_details(text,text,integer,integer,integer) to authenticated;
grant execute on function public.admin_set_competition_odds(text,jsonb) to authenticated;
grant execute on function public.admin_assign_competition_team(text,uuid,text) to authenticated;
grant execute on function public.admin_set_competition_teams(text,jsonb) to authenticated;
grant execute on function public.admin_set_competition_state(text,boolean) to authenticated;
grant execute on function public.place_competition_bet(text,uuid,integer) to authenticated;
grant execute on function public.public_competition_bet_totals() to authenticated;
grant execute on function public.admin_settle_competition(text,jsonb) to authenticated;
grant execute on function public.admin_add_player(text,text,text,text) to authenticated;
grant execute on function public.admin_transfer(uuid,uuid,integer,text) to authenticated;
grant execute on function public.admin_reveal(integer) to authenticated;

insert into public.competitions(event_key,sort_order,title,kind,description)
values
 ('vandel-2026',1,'Vandel 2026','individual','Spørsmålene fra i fjor. Hvem får flest poeng i Vandel 2026?'),
 ('koppetarn',2,'Koppetårn','team','Hvilket lag bygger det høyeste koppetårnet?'),
 ('jeopardy',3,'Jeopardy','team','Hvilket lag vinner?'),
 ('stovelkast',4,'Støvelkast','individual','Hvem vinner støvelkast?'),
 ('vedflytting',5,'Vedflytting i lag','team','Hvilket lag bruker kortest tid?'),
 ('svampestafett',6,'Svampestafett','team','Hvilket lag bruker kortest tid?'),
 ('beregning-sko',7,'Beregning','team','Lagene velger hvor langt unna startstreken skoen skal ligge. Hvilket lag plasserer den lengst unna, samtidig som Kristian rekker å løpe ut, hente skoen og tilbake innen 30 sekunder?'),
 ('spikerslag',8,'Spikerslag','team',''),
 ('tidssans',9,'Tidssans','individual','Alle står i ringen med øynene åpne og hopper raskt på stedet. Tell inni deg og rekk opp hånden når du tror det har gått 70 sekunder. Nærmest vinner. Hvem vinner?'),
 ('lego-kommunikasjon',10,'Lego-kommunikasjon','team','Bygg Lego uten å se, bare ved hjelp av lagkameratenes kommunikasjon. Hvilket lag vinner?'),
 ('norges-dummeste',11,'Norges dummeste','individual','Hvem vinner?'),
 ('ikke-lov-a-le',12,'Ikke lov å le','individual','Hvem får flest fliringer?'),
 ('kveldspost-dueller',13,'Kveldspost · Dueller','duel','Utfordre hverandre i beerpong, kast nærmest streken og andre aktiviteter. Duellene og eventuelle innsatser avtales av deltakerne.'),
 ('roulette-lordag',14,'Lørdag morgen · Roulette','roulette','Velg svart, hvit eller grønn.'),
 ('bank-lordag',15,'Lørdagsbanken','bank','Mulighet for å låne spillmynter på vilkår som arrangørene bestemmer. Rente og nedbetaling avtales før lån åpnes.')
on conflict(event_key) do nothing;

insert into public.competition_outcomes(event_key,label,odds,sort_order)
values
 ('vandel-2026','Andreas',2.00,1),('vandel-2026','Magnus',2.00,2),('vandel-2026','Adrian',2.00,3),('vandel-2026','Edvard',2.00,4),('vandel-2026','Petter S',2.00,5),('vandel-2026','Petter W',2.00,6),('vandel-2026','Bendik',null,7),
 ('koppetarn','Lag 1',2.00,1),('koppetarn','Lag 2',2.00,2),('koppetarn','Lag 3',2.00,3),
 ('jeopardy','Lag 1',2.00,1),('jeopardy','Lag 2',2.00,2),('jeopardy','Lag 3',2.00,3),
 ('stovelkast','Andreas',1.80,1),('stovelkast','Magnus',2.00,2),('stovelkast','Adrian',2.00,3),('stovelkast','Edvard',2.50,4),('stovelkast','Petter S',2.00,5),('stovelkast','Petter W',2.00,6),('stovelkast','Bendik',null,7),
 ('vedflytting','Lag 1',2.00,1),('vedflytting','Lag 2',2.00,2),('vedflytting','Lag 3',2.00,3),
 ('svampestafett','Lag 1',2.00,1),('svampestafett','Lag 2',2.00,2),('svampestafett','Lag 3',2.00,3),
 ('beregning-sko','Lag 1',2.00,1),('beregning-sko','Lag 2',2.00,2),('beregning-sko','Lag 3',2.00,3),
 ('spikerslag','Lag 1',2.00,1),('spikerslag','Lag 2',2.00,2),('spikerslag','Lag 3',2.00,3),
 ('tidssans','Andreas',2.00,1),('tidssans','Magnus',2.00,2),('tidssans','Adrian',2.00,3),('tidssans','Edvard',2.00,4),('tidssans','Petter S',2.00,5),('tidssans','Petter W',2.00,6),('tidssans','Bendik',null,7),
 ('lego-kommunikasjon','Lag 1',2.00,1),('lego-kommunikasjon','Lag 2',2.00,2),('lego-kommunikasjon','Lag 3',2.00,3),
 ('norges-dummeste','Andreas',2.00,1),('norges-dummeste','Magnus',2.00,2),('norges-dummeste','Adrian',2.00,3),('norges-dummeste','Edvard',2.00,4),('norges-dummeste','Petter S',2.00,5),('norges-dummeste','Petter W',2.00,6),('norges-dummeste','Bendik',null,7),
 ('ikke-lov-a-le','Andreas',3.00,1),('ikke-lov-a-le','Magnus',2.50,2),('ikke-lov-a-le','Adrian',4.00,3),('ikke-lov-a-le','Edvard',2.00,4),('ikke-lov-a-le','Petter S',3.00,5),('ikke-lov-a-le','Petter W',3.50,6),('ikke-lov-a-le','Bendik',null,7),
 ('roulette-lordag','Svart',null,1),('roulette-lordag','Hvit',null,2),('roulette-lordag','Grønn',null,3)
on conflict(event_key,label) do nothing;

-- Administrators may see the full standings. Participants can request only their
-- own balance and place after the reveal; the result does not expose other balances.
create or replace function public.revealed_rankings()
returns table(display_name text,balance integer,place integer)
language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  return query with balances as (
    select p.id,p.display_name,
      coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::integer as bal
    from public.players p left join public.ledger l on l.to_player=p.id or l.from_player=p.id
    where p.role='player' group by p.id
  ) select ranked.display_name,ranked.bal,ranked.place from (
    select b.display_name,b.bal,row_number() over(order by b.bal desc,b.display_name)::integer as place from balances b
  ) ranked;
end $$;

create or replace function public.my_ranking()
returns table(display_name text,balance integer,place integer)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null or public.my_player_id() is null then raise exception 'Ikke registrert'; end if;
  if not exists(select 1 from public.game_settings where id=1 and revealed) then raise exception 'Ikke avslørt'; end if;
  return query with balances as (
    select p.id,p.display_name,
      coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::integer as bal
    from public.players p left join public.ledger l on l.to_player=p.id or l.from_player=p.id
    where p.role='player' group by p.id
  ), ranked as (
    select b.id,b.display_name,b.bal,row_number() over(order by b.bal desc,b.display_name)::integer as place from balances b
  ) select r.display_name,r.bal,r.place from ranked r where r.id=public.my_player_id();
end $$;

revoke all on function public.revealed_rankings() from public,anon;
revoke all on function public.my_ranking() from public,anon;
grant execute on function public.revealed_rankings() to authenticated;
grant execute on function public.my_ranking() to authenticated;
