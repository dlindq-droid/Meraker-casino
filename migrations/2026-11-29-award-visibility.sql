-- Admins control whether each current award leader is revealed to participants.
create table if not exists public.award_visibility(
  award_key text primary key check(award_key in ('shark','diplomat','gambler','spy','duelist','comeback','scrooge','traitor','king')),
  is_open boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.award_visibility(award_key) values
  ('shark'),('diplomat'),('gambler'),('spy'),('duelist'),('comeback'),('scrooge'),('traitor'),('king')
on conflict(award_key) do nothing;
alter table public.award_visibility enable row level security;
revoke all on public.award_visibility from public,anon,authenticated;
grant select on public.award_visibility to authenticated;
drop policy if exists "award visibility readable" on public.award_visibility;
create policy "award visibility readable" on public.award_visibility
  for select to authenticated using(true);

create or replace function public.admin_set_award_visibility(p_award_key text,p_open boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_open is null or not exists(select 1 from public.award_visibility where award_key=p_award_key) then
    raise exception 'Ukjent utmerkelse';
  end if;
  update public.award_visibility set is_open=p_open,updated_at=now() where award_key=p_award_key;
end $$;
revoke all on function public.admin_set_award_visibility(text,boolean) from public,anon,authenticated;
grant execute on function public.admin_set_award_visibility(text,boolean) to authenticated;

-- The same RPC serves admins and players. Admins get every leader; players
-- receive a name and statistic only when that award has been opened.
create or replace function public.admin_award_leaders()
returns table(award_key text,leader_name text,metric_label text)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
  with player_set as (
    select id,display_name from public.players where role='player'
  ), payouts as (
    select to_player player_id,max(amount)::numeric score from public.ledger
    where to_player is not null and (reason like 'Bettinggevinst:%' or reason like 'Roulette-utbetaling%' or reason like 'Roulettegevinst:%')
    group by to_player
  ), contract_parties as (
    select proposer player_id from public.contracts where status='settled'
    union all select counterparty from public.contracts where status='settled'
  ), contracts_count as (
    select player_id,count(*)::numeric score from contract_parties group by player_id
  ), all_bets as (
    select player_id from public.competition_bets union all select player_id from public.roulette_bets
  ), bet_count as (
    select player_id,count(*)::numeric score from all_bets group by player_id
  ), mission_count as (
    select player_id,count(*)::numeric score from public.secret_missions where completed group by player_id
  ), wins as (
    select winner_id player_id from public.challenge_matches where status='completed' and winner_id is not null
    union all select winner_id from public.dice_duels where status='settled' and winner_id is not null
  ), win_count as (
    select player_id,count(*)::numeric score from wins group by player_id
  ), movements as (
    select p.id player_id,p.display_name,l.created_at,l.id,
      case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end delta
    from player_set p join public.ledger l on l.to_player=p.id or l.from_player=p.id
  ), balance_steps as (
    select player_id,display_name,created_at,id,
      sum(delta) over(partition by player_id order by created_at,id rows between unbounded preceding and current row) balance
    from movements
  ), comeback_steps as (
    select player_id,display_name,
      balance-min(balance) over(partition by player_id order by created_at,id rows between unbounded preceding and current row) score
    from balance_steps
  ), comeback as (
    select player_id,max(score)::numeric score from comeback_steps group by player_id
  ), spend as (
    select from_player player_id,sum(amount)::numeric score from public.ledger where from_player is not null group by from_player
  ), betrayal as (
    select dm.player_id,count(*)::numeric score from public.dilemma_members dm
    join public.dilemmas d on d.id=dm.dilemma_id and d.status='settled'
    where dm.choice='svik' group by dm.player_id
  ), current_balance as (
    select p.id player_id,coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::numeric score
    from player_set p left join public.ledger l on l.to_player=p.id or l.from_player=p.id group by p.id
  ), score_rows as (
    select 'shark'::text award_key,p.id player_id,p.display_name,coalesce(x.score,0)::numeric score from player_set p left join payouts x on x.player_id=p.id
    union all select 'diplomat',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join contracts_count x on x.player_id=p.id
    union all select 'gambler',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join bet_count x on x.player_id=p.id
    union all select 'spy',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join mission_count x on x.player_id=p.id
    union all select 'duelist',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join win_count x on x.player_id=p.id
    union all select 'comeback',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join comeback x on x.player_id=p.id
    union all select 'scrooge',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join spend x on x.player_id=p.id
    union all select 'traitor',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join betrayal x on x.player_id=p.id
    union all select 'king',p.id,p.display_name,coalesce(x.score,0)::numeric from player_set p left join current_balance x on x.player_id=p.id
  ), ranked as (
    select s.*,rank() over(partition by s.award_key order by
      case when s.award_key='scrooge' then -s.score else s.score end desc) as place
    from score_rows s
  )
  select v.award_key,
    case when public.is_admin() or v.is_open then
      string_agg(r.display_name,', ' order by r.display_name) filter(where r.place=1 and (r.award_key='king' or r.score>0))
    else null end,
    case when public.is_admin() or v.is_open then
      case when max(r.score) filter(where r.place=1) is null then ''
        when v.award_key='shark' then 'Største enkeltutbetaling: '||to_char(max(r.score) filter(where r.place=1),'FM999999990')||' mynter'
        when v.award_key='diplomat' then to_char(max(r.score) filter(where r.place=1),'FM999999990')||' godkjente avtaler'
        when v.award_key='gambler' then to_char(max(r.score) filter(where r.place=1),'FM999999990')||' innsatser'
        when v.award_key='spy' then to_char(max(r.score) filter(where r.place=1),'FM999999990')||' fullførte oppdrag'
        when v.award_key='duelist' then to_char(max(r.score) filter(where r.place=1),'FM999999990')||' vunne dueller'
        when v.award_key='comeback' then 'Største opptur: '||to_char(max(r.score) filter(where r.place=1),'FM999999990')||' mynter'
        when v.award_key='scrooge' then to_char(max(r.score) filter(where r.place=1),'FM999999990')||' mynter brukt'
        when v.award_key='traitor' then 'Flest svik i dilemmaspill'
        else 'Skjult for deltakerne · oppdateres ved finalen' end
    else null end
  from public.award_visibility v join ranked r on r.award_key=v.award_key
  group by v.award_key,v.is_open;
end $$;
revoke all on function public.admin_award_leaders() from public,anon,authenticated;
grant execute on function public.admin_award_leaders() to authenticated;
