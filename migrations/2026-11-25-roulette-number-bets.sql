-- Full European roulette betting board for Meråker Casino.
-- Players can see only their own placements; anonymous totals are exposed after closing.

create table if not exists public.roulette_bets (
  id uuid primary key default gen_random_uuid(),
  event_key text not null references public.competitions(event_key) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  selection text not null check (
    selection in ('red','black','even','odd','low','high')
    or selection ~ '^number:(0|[1-9]|[12][0-9]|3[0-6])$'
    or selection ~ '^(dozen|column):[1-3]$'
  ),
  stake integer not null check (stake between 1 and 25),
  odds_snapshot numeric not null check (odds_snapshot in (1,2,35)),
  created_at timestamptz not null default now()
);

create index if not exists roulette_bets_event_player_idx
  on public.roulette_bets(event_key,player_id);

create table if not exists public.roulette_results (
  event_key text primary key references public.competitions(event_key) on delete cascade,
  result_number integer not null check (result_number between 0 and 36),
  settled_at timestamptz not null default now()
);

alter table public.roulette_bets enable row level security;
alter table public.roulette_results enable row level security;
revoke all on public.roulette_bets,public.roulette_results from public,anon,authenticated;
grant select on public.roulette_bets,public.roulette_results to authenticated;
drop policy if exists "own roulette bets or admin" on public.roulette_bets;
create policy "own roulette bets or admin" on public.roulette_bets
  for select to authenticated using (public.is_admin() or player_id=public.my_player_id());
drop policy if exists "roulette result visible" on public.roulette_results;
create policy "roulette result visible" on public.roulette_results
  for select to authenticated using (true);

create or replace function public.place_roulette_bets(p_event_key text,p_bets jsonb)
returns integer language plpgsql security definer set search_path=public as $$
declare
  v_player uuid;
  v_comp public.competitions%rowtype;
  v_item jsonb;
  v_selection text;
  v_stake integer;
  v_odds numeric;
  v_total integer:=0;
  v_used integer:=0;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan bette'; end if;
  if p_bets is null or jsonb_typeof(p_bets) is distinct from 'array' or jsonb_array_length(p_bets)=0 then raise exception 'Velg minst ett felt'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' then raise exception 'Ukjent roulettespill'; end if;
  if v_comp.status<>'open' then raise exception 'Roulette-betting er stengt'; end if;

  for v_item in select value from jsonb_array_elements(p_bets) loop
    v_selection:=v_item->>'selection';
    v_stake:=(v_item->>'stake')::integer;
    if v_selection is null or not (
      v_selection in ('red','black','even','odd','low','high')
      or v_selection ~ '^number:(0|[1-9]|[12][0-9]|3[0-6])$'
      or v_selection ~ '^(dozen|column):[1-3]$'
    ) then raise exception 'Ugyldig roulettefelt'; end if;
    if v_stake is null or v_stake<1 then raise exception 'Hver sjetong må være minst 1 mynt'; end if;
    v_total:=v_total+v_stake;
  end loop;

  select coalesce(sum(stake),0)::integer into v_used
    from public.roulette_bets where event_key=p_event_key and player_id=v_player;
  if v_used+v_total>25 then raise exception 'Maks innsats er 25 mynter totalt på roulette'; end if;
  if public.player_balance(v_player)<v_total then raise exception 'Du har ikke nok mynter'; end if;

  for v_item in select value from jsonb_array_elements(p_bets) loop
    v_selection:=v_item->>'selection';
    v_stake:=(v_item->>'stake')::integer;
    v_odds:=case
      when v_selection like 'number:%' then 35
      when v_selection like 'dozen:%' or v_selection like 'column:%' then 2
      else 1
    end;
    insert into public.roulette_bets(event_key,player_id,selection,stake,odds_snapshot)
      values(p_event_key,v_player,v_selection,v_stake,v_odds);
    insert into public.ledger(from_player,to_player,amount,reason)
      values(v_player,null,v_stake,left('Roulette-innsats: '||v_selection,250));
  end loop;
  return v_total;
end $$;

revoke all on function public.place_roulette_bets(text,jsonb) from public,anon;
grant execute on function public.place_roulette_bets(text,jsonb) to authenticated;

create or replace function public.public_roulette_bet_totals(p_event_key text)
returns table(selection text,total_stake integer)
language plpgsql stable security definer set search_path=public as $$
declare v_status text;
begin
  if auth.uid() is null then raise exception 'Logg inn for å se summer'; end if;
  select status into v_status from public.competitions where event_key=p_event_key and kind='roulette';
  if v_status not in ('closed','settled') then return; end if;
  return query select b.selection,sum(b.stake)::integer
    from public.roulette_bets b where b.event_key=p_event_key group by b.selection order by b.selection;
end $$;

revoke all on function public.public_roulette_bet_totals(text) from public,anon;
grant execute on function public.public_roulette_bet_totals(text) to authenticated;

create or replace function public.admin_settle_roulette_number(p_event_key text,p_result_number integer)
returns void language plpgsql security definer set search_path=public as $$
declare
  v_comp public.competitions%rowtype;
  v_bet record;
  v_num integer;
  v_wins boolean;
  v_multiplier integer;
  v_reds integer[]:=array[1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36];
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_result_number is null or p_result_number<0 or p_result_number>36 then raise exception 'Resultatet må være et tall fra 0 til 36'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' then raise exception 'Ukjent roulettespill'; end if;
  if v_comp.status<>'closed' then raise exception 'Steng betting før roulette gjøres opp'; end if;
  if exists(select 1 from public.roulette_results where event_key=p_event_key) then raise exception 'Roulette er allerede gjort opp'; end if;

  insert into public.roulette_results(event_key,result_number)
    values(p_event_key,p_result_number);

  for v_bet in select * from public.roulette_bets where event_key=p_event_key loop
    v_wins:=false;
    if v_bet.selection like 'number:%' then
      v_num:=split_part(v_bet.selection,':',2)::integer;
      v_wins:=p_result_number=v_num;
    elsif v_bet.selection='red' then
      v_wins:=p_result_number=any(v_reds);
    elsif v_bet.selection='black' then
      v_wins:=p_result_number>0 and not (p_result_number=any(v_reds));
    elsif v_bet.selection='even' then
      v_wins:=p_result_number>0 and mod(p_result_number,2)=0;
    elsif v_bet.selection='odd' then
      v_wins:=p_result_number>0 and mod(p_result_number,2)=1;
    elsif v_bet.selection='low' then
      v_wins:=p_result_number between 1 and 18;
    elsif v_bet.selection='high' then
      v_wins:=p_result_number between 19 and 36;
    elsif v_bet.selection like 'dozen:%' then
      v_num:=split_part(v_bet.selection,':',2)::integer;
      v_wins:=case v_num when 1 then p_result_number between 1 and 12 when 2 then p_result_number between 13 and 24 else p_result_number between 25 and 36 end;
    elsif v_bet.selection like 'column:%' then
      v_num:=split_part(v_bet.selection,':',2)::integer;
      v_wins:=p_result_number>0 and mod(p_result_number,3)=case v_num when 1 then 1 when 2 then 2 else 0 end;
    end if;
    if v_wins then
      v_multiplier:=v_bet.odds_snapshot::integer+1;
      insert into public.ledger(from_player,to_player,amount,reason)
        values(null,v_bet.player_id,v_bet.stake*v_multiplier,left('Roulette-utbetaling · '||v_bet.selection,250));
    end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;

revoke all on function public.admin_settle_roulette_number(text,integer) from public,anon;
grant execute on function public.admin_settle_roulette_number(text,integer) to authenticated;
