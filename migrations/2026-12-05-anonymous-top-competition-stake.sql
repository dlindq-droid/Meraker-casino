begin;

-- Publish only the highest total stake per participant for an open event and
-- the number of participants tied at that amount. This intentionally exposes
-- neither player identities nor selected outcomes.
create or replace function public.public_competition_top_stake(p_event_key text)
returns table(max_stake integer,player_count integer)
language sql stable security definer set search_path=public as $$
  with per_player as (
    select b.player_id,sum(b.stake)::integer as total_stake
    from public.competition_bets b
    join public.competitions c on c.event_key=b.event_key
    where b.event_key=p_event_key and c.status='open'
    group by b.player_id
  ), top_value as (
    select max(total_stake) as amount from per_player
  )
  select coalesce(t.amount,0)::integer,
         count(p.player_id)::integer
  from top_value t
  left join per_player p on p.total_stake=t.amount
  group by t.amount;
$$;

revoke all on function public.public_competition_top_stake(text) from public,anon;
grant execute on function public.public_competition_top_stake(text) to authenticated;

commit;
