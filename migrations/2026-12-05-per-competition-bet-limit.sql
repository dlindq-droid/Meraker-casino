-- Configurable total stake cap per standard betting competition.
alter table public.competitions
  add column if not exists max_stake integer not null default 20;
alter table public.competitions
  drop constraint if exists competitions_max_stake_check;
alter table public.competitions
  add constraint competitions_max_stake_check check (max_stake between 1 and 100000);

drop function if exists public.list_competitions();
create function public.list_competitions()
returns table(
  event_key text,sort_order smallint,title text,kind text,status text,
  description text,first_place_coins integer,second_place_coins integer,
  third_place_coins integer,max_stake integer
)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
    select c.event_key,c.sort_order,c.title,c.kind,c.status,
      case when public.is_admin() or c.status<>'draft' then c.description else null end,
      case when public.is_admin() or c.status<>'draft' then c.first_place_coins else null end,
      case when public.is_admin() or c.status<>'draft' then c.second_place_coins else null end,
      case when public.is_admin() or c.status<>'draft' then c.third_place_coins else null end,
      c.max_stake
    from public.competitions c order by c.sort_order;
end $$;
revoke all on function public.list_competitions() from public,anon;
grant execute on function public.list_competitions() to authenticated;

create or replace function public.admin_set_competition_max_stake(p_event_key text,p_max_stake integer)
returns void language plpgsql security definer set search_path=public as $$
declare v_status text; v_highest_used integer;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_max_stake is null or p_max_stake<1 or p_max_stake>100000 then
    raise exception 'Maksinnsatsen må være mellom 1 og 100 000 mynter';
  end if;
  select status into v_status from public.competitions where event_key=p_event_key for update;
  if v_status is null or v_status='settled' then raise exception 'Oppgaven finnes ikke, eller er allerede gjort opp'; end if;
  select coalesce(max(used),0)::integer into v_highest_used from (
    select sum(stake)::integer as used from public.competition_bets
    where event_key=p_event_key group by player_id
  ) totals;
  if p_max_stake<v_highest_used then
    raise exception 'Maksinnsatsen kan ikke settes lavere enn det noen allerede har satset (% mynter)',v_highest_used;
  end if;
  update public.competitions set max_stake=p_max_stake where event_key=p_event_key;
end $$;

create or replace function public.place_competition_bet(p_event_key text,p_outcome_id uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_odds numeric; v_title text; v_kind text; v_bet uuid; v_used integer; v_limit integer;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then raise exception 'Bare deltakere kan bette'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_event_key||':'||v_player::text,0));
  select c.title,c.kind,c.max_stake into v_title,v_kind,v_limit
    from public.competitions c where c.event_key=p_event_key and c.status='open' for update;
  if v_title is null then raise exception 'Bettingen er stengt'; end if;
  if v_kind='roulette' then v_limit:=25; end if;
  select o.odds into v_odds from public.competition_outcomes o where o.id=p_outcome_id and o.event_key=p_event_key;
  if v_odds is null then raise exception 'Ugyldig utfall eller odds'; end if;
  select coalesce(sum(b.stake),0)::integer into v_used
    from public.competition_bets b where b.event_key=p_event_key and b.player_id=v_player;
  if v_used+p_stake>v_limit then raise exception 'Maks % mynter totalt per deltaker på denne konkurransen',v_limit; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter på saldoen'; end if;
  insert into public.competition_bets(event_key,player_id,outcome_id,stake,odds_snapshot)
    values(p_event_key,v_player,p_outcome_id,p_stake,v_odds) returning id into v_bet;
  insert into public.ledger(from_player,to_player,amount,reason,competition_event_key)
    values(v_player,null,p_stake,left('Betting: '||v_title,250),p_event_key);
  return v_bet;
end $$;

revoke all on function public.admin_set_competition_max_stake(text,integer),public.place_competition_bet(text,uuid,integer) from public,anon,authenticated;
grant execute on function public.admin_set_competition_max_stake(text,integer),public.place_competition_bet(text,uuid,integer) to authenticated;
