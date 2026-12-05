-- Private live award standings. Returns only category leaders and their
-- aggregate metric, and only to authenticated administrators.
create or replace function public.admin_award_leaders()
returns table(award_key text,leader_name text,metric_label text)
language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;

  return query
  with scores as (
    select p.display_name,coalesce(max(l.amount),0)::numeric score
    from public.players p left join public.ledger l on l.to_player=p.id
      and (l.reason like 'Bettinggevinst:%' or l.reason like 'Roulette-utbetaling%')
    where p.role='player' group by p.id,p.display_name
  ), top_score as (select max(score) score from scores)
  select 'shark'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then 'Største enkeltutbetaling: '||to_char(t.score,'FM999999990')||' mynter' else '' end
  from top_score t;

  return query
  with counts as (
    select p.display_name,count(c.id)::numeric score from public.players p
    left join public.contracts c on c.status='settled' and p.id in (c.proposer,c.counterparty)
    where p.role='player' group by p.id,p.display_name
  ), top_score as (select max(score) score from counts)
  select 'diplomat'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from counts s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' godkjente avtaler' else '' end
  from top_score t;

  return query
  with bet_counts as (
    select player_id,count(*)::numeric score from (
      select player_id from public.competition_bets union all
      select player_id from public.roulette_bets
    ) b group by player_id
  ), scores as (
    select p.display_name,coalesce(b.score,0)::numeric score from public.players p
    left join bet_counts b on b.player_id=p.id where p.role='player'
  ), top_score as (select max(score) score from scores)
  select 'gambler'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' innsatser' else '' end
  from top_score t;

  return query
  with scores as (
    select p.display_name,count(m.player_id)::numeric score from public.players p
    left join public.secret_missions m on m.player_id=p.id and m.completed
    where p.role='player' group by p.id,p.display_name
  ), top_score as (select max(score) score from scores)
  select 'spy'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' fullførte oppdrag' else '' end
  from top_score t;

  return query
  with wins as (
    select winner_id player_id from public.challenge_matches where status='completed' and winner_id is not null
    union all select winner_id from public.dice_duels where status='settled' and winner_id is not null
  ), win_counts as (select player_id,count(*)::numeric score from wins group by player_id),
  scores as (select p.display_name,coalesce(w.score,0)::numeric score from public.players p left join win_counts w on w.player_id=p.id where p.role='player'),
  top_score as (select max(score) score from scores)
  select 'duelist'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' vunne dueller' else '' end
  from top_score t;

  return query
  with movements as (
    select p.id player_id,p.display_name,l.created_at,l.id,
      case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end delta
    from public.players p join public.ledger l on l.to_player=p.id or l.from_player=p.id
    where p.role='player'
  ), balances as (
    select player_id,display_name,created_at,id,
      sum(delta) over(partition by player_id order by created_at,id rows between unbounded preceding and current row) balance
    from movements
  ), recovery_values as (
    select player_id,display_name,
      balance-min(balance) over(partition by player_id order by created_at,id rows between unbounded preceding and current row) score
    from balances
  ), recovery as (
    select player_id,display_name,max(score) score from recovery_values group by player_id,display_name
  ), scores as (
    select p.display_name,coalesce(max(r.score),0)::numeric score from public.players p
    left join recovery r on r.player_id=p.id where p.role='player' group by p.id,p.display_name
  ), top_score as (select max(score) score from scores)
  select 'comeback'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then 'Største opptur: '||to_char(t.score,'FM999999990')||' mynter' else '' end
  from top_score t;

  return query
  with spent as (
    select from_player player_id,sum(amount)::numeric score from public.ledger where from_player is not null group by from_player
  ), scores as (
    select p.display_name,coalesce(s.score,0)::numeric score from public.players p left join spent s on s.player_id=p.id where p.role='player'
  ), top_score as (select min(score) score from scores)
  select 'scrooge'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' mynter brukt' else '' end
  from top_score t;

  return query
  with scores as (
    select p.display_name,count(dm.player_id)::numeric score from public.players p
    left join public.dilemma_members dm on dm.player_id=p.id and dm.choice='svik'
    left join public.dilemmas d on d.id=dm.dilemma_id and d.status='settled'
    where p.role='player' and d.id is not null group by p.id,p.display_name
  ), top_score as (select max(score) score from scores)
  select 'traitor'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from scores s,top_score t where s.score=t.score and t.score>0),
    case when t.score>0 then to_char(t.score,'FM999999990')||' svik' else 'Ikke aktivert i årets opplegg' end
  from top_score t;

  return query
  with balances as (
    select p.display_name,coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::numeric score
    from public.players p left join public.ledger l on l.to_player=p.id or l.from_player=p.id
    where p.role='player' group by p.id,p.display_name
  ), top_score as (select max(score) score from balances)
  select 'king'::text,
    (select string_agg(s.display_name,', ' order by s.display_name) from balances s,top_score t where s.score=t.score),
    'Skjult for deltakerne · oppdateres ved finalen'
  from top_score t;
end $$;

revoke all on function public.admin_award_leaders() from public,anon,authenticated;
grant execute on function public.admin_award_leaders() to authenticated;
