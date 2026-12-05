-- Repeated roulette rounds and admin-controlled per-player stake cap.
alter table public.competitions
  add column if not exists roulette_round_number integer not null default 1,
  add column if not exists roulette_max_stake integer not null default 25;
alter table public.competitions drop constraint if exists competitions_roulette_max_stake_check;
alter table public.competitions add constraint competitions_roulette_max_stake_check check (roulette_max_stake between 1 and 150);

alter table public.roulette_bets add column if not exists round_number integer not null default 1;
alter table public.roulette_results add column if not exists round_number integer not null default 1;
do $$
declare v_pk text;
begin
  select conname into v_pk from pg_constraint where conrelid='public.roulette_results'::regclass and contype='p';
  if v_pk is not null then execute format('alter table public.roulette_results drop constraint %I',v_pk); end if;
  alter table public.roulette_results add constraint roulette_results_pkey primary key(event_key,round_number);
end $$;
create unique index if not exists roulette_bets_event_round_id_idx on public.roulette_bets(event_key,round_number,id);

drop function if exists public.list_competitions();
create function public.list_competitions()
returns table(
  event_key text,sort_order smallint,title text,kind text,status text,description text,
  first_place_coins integer,second_place_coins integer,third_place_coins integer,
  roulette_round_number integer,roulette_max_stake integer
)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query select c.event_key,c.sort_order,c.title,c.kind,c.status,
    case when public.is_admin() or c.status<>'draft' then c.description else null end,
    case when public.is_admin() or c.status<>'draft' then c.first_place_coins else null end,
    case when public.is_admin() or c.status<>'draft' then c.second_place_coins else null end,
    case when public.is_admin() or c.status<>'draft' then c.third_place_coins else null end,
    c.roulette_round_number,c.roulette_max_stake
  from public.competitions c order by c.sort_order;
end $$;
revoke all on function public.list_competitions() from public,anon;
grant execute on function public.list_competitions() to authenticated;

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
    v_selection:=v_item->>'selection'; v_stake:=(v_item->>'stake')::integer;
    if v_selection is null or not (v_selection in ('red','black','even','odd','low','high') or v_selection ~ '^number:(0|[1-9]|[12][0-9]|3[0-6])$' or v_selection ~ '^(dozen|column):[1-3]$') then raise exception 'Ugyldig roulettefelt'; end if;
    if v_stake is null or v_stake<1 then raise exception 'Hver sjetong må være minst 1 mynt'; end if;
    v_total:=v_total+v_stake;
  end loop;
  select coalesce(sum(stake),0)::integer into v_used from public.roulette_bets where event_key=p_event_key and player_id=v_player and round_number=v_comp.roulette_round_number;
  if v_used+v_total>v_comp.roulette_max_stake then raise exception 'Maks innsats er % mynter totalt på roulette',v_comp.roulette_max_stake; end if;
  if public.player_balance(v_player)<v_total then raise exception 'Du har ikke nok mynter'; end if;
  for v_item in select value from jsonb_array_elements(p_bets) loop
    v_selection:=v_item->>'selection'; v_stake:=(v_item->>'stake')::integer;
    v_odds:=case when v_selection like 'number:%' then 35 when v_selection like 'dozen:%' or v_selection like 'column:%' then 2 else 1 end;
    insert into public.roulette_bets(event_key,round_number,player_id,selection,stake,odds_snapshot) values(p_event_key,v_comp.roulette_round_number,v_player,v_selection,v_stake,v_odds);
    insert into public.ledger(from_player,to_player,amount,reason) values(v_player,null,v_stake,left('Roulette-innsats: '||v_selection,250));
  end loop;
  return v_total;
end $$;

drop function if exists public.public_roulette_bet_totals(text);
create or replace function public.public_roulette_bet_totals(p_event_key text,p_round_number integer default null)
returns table(selection text,total_stake integer) language plpgsql stable security definer set search_path=public as $$
declare v_status text; v_round integer;
begin
  if auth.uid() is null then raise exception 'Logg inn for å se summer'; end if;
  select status,roulette_round_number into v_status,v_round from public.competitions where event_key=p_event_key and kind='roulette';
  if p_round_number is not null then v_round:=p_round_number; end if;
  if v_status not in ('closed','settled') then return; end if;
  return query select b.selection,sum(b.stake)::integer from public.roulette_bets b where b.event_key=p_event_key and b.round_number=v_round group by b.selection order by b.selection;
end $$;
revoke all on function public.public_roulette_bet_totals(text,integer) from public,anon;
grant execute on function public.public_roulette_bet_totals(text,integer) to authenticated;

create or replace function public.admin_set_roulette_max_stake(p_event_key text,p_max_stake integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_status text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_max_stake is null or p_max_stake<1 or p_max_stake>150 then raise exception 'Maksinnsatsen må være mellom 1 og 150 mynter'; end if;
  select status into v_status from public.competitions where event_key=p_event_key and kind='roulette' for update;
  if v_status is null then raise exception 'Ukjent roulettespill'; end if;
  if v_status not in ('draft','closed','settled') then raise exception 'Endre maksinnsatsen mellom rundene'; end if;
  update public.competitions set roulette_max_stake=p_max_stake where event_key=p_event_key;
end $$;
revoke all on function public.admin_set_roulette_max_stake(text,integer) from public,anon;
grant execute on function public.admin_set_roulette_max_stake(text,integer) to authenticated;

create or replace function public.admin_start_next_roulette_round(p_event_key text)
returns integer language plpgsql security definer set search_path=public as $$
declare v_comp public.competitions%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' then raise exception 'Ukjent roulettespill'; end if;
  if v_comp.status<>'settled' then raise exception 'Gjør opp runden før dere starter den neste'; end if;
  update public.competitions set roulette_round_number=roulette_round_number+1,status='open' where event_key=p_event_key returning roulette_round_number into v_comp.roulette_round_number;
  return v_comp.roulette_round_number;
end $$;
revoke all on function public.admin_start_next_roulette_round(text) from public,anon;
grant execute on function public.admin_start_next_roulette_round(text) to authenticated;

create or replace function public.admin_settle_roulette_number(p_event_key text,p_result_number integer)
returns void language plpgsql security definer set search_path=public as $$
declare
  v_comp public.competitions%rowtype; v_bet record; v_num integer; v_wins boolean; v_multiplier integer;
  v_reds integer[]:=array[1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36];
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_result_number is null or p_result_number<0 or p_result_number>36 then raise exception 'Resultatet må være et tall fra 0 til 36'; end if;
  select * into v_comp from public.competitions where event_key=p_event_key for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' then raise exception 'Ukjent roulettespill'; end if;
  if v_comp.status<>'closed' then raise exception 'Steng betting før roulette gjøres opp'; end if;
  if exists(select 1 from public.roulette_results where event_key=p_event_key and round_number=v_comp.roulette_round_number) then raise exception 'Roulette-runden er allerede gjort opp'; end if;
  insert into public.roulette_results(event_key,round_number,result_number) values(p_event_key,v_comp.roulette_round_number,p_result_number);
  for v_bet in select * from public.roulette_bets where event_key=p_event_key and round_number=v_comp.roulette_round_number loop
    v_wins:=false;
    if v_bet.selection like 'number:%' then v_num:=split_part(v_bet.selection,':',2)::integer; v_wins:=p_result_number=v_num;
    elsif v_bet.selection='red' then v_wins:=p_result_number=any(v_reds);
    elsif v_bet.selection='black' then v_wins:=p_result_number>0 and not (p_result_number=any(v_reds));
    elsif v_bet.selection='even' then v_wins:=p_result_number>0 and mod(p_result_number,2)=0;
    elsif v_bet.selection='odd' then v_wins:=p_result_number>0 and mod(p_result_number,2)=1;
    elsif v_bet.selection='low' then v_wins:=p_result_number between 1 and 18;
    elsif v_bet.selection='high' then v_wins:=p_result_number between 19 and 36;
    elsif v_bet.selection like 'dozen:%' then v_num:=split_part(v_bet.selection,':',2)::integer; v_wins:=case v_num when 1 then p_result_number between 1 and 12 when 2 then p_result_number between 13 and 24 else p_result_number between 25 and 36 end;
    elsif v_bet.selection like 'column:%' then v_num:=split_part(v_bet.selection,':',2)::integer; v_wins:=p_result_number>0 and mod(p_result_number,3)=case v_num when 1 then 1 when 2 then 2 else 0 end;
    end if;
    if v_wins then v_multiplier:=v_bet.odds_snapshot::integer+1; insert into public.ledger(from_player,to_player,amount,reason) values(null,v_bet.player_id,v_bet.stake*v_multiplier,left('Roulette-utbetaling · '||v_bet.selection,250)); end if;
  end loop;
  update public.competitions set status='settled' where event_key=p_event_key;
end $$;
revoke all on function public.admin_settle_roulette_number(text,integer) from public,anon;
grant execute on function public.admin_settle_roulette_number(text,integer) to authenticated;

update public.competitions set title='Roulette' where event_key='roulette-lordag' and kind='roulette';
