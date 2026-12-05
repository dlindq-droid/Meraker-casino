-- Let administrators reset an opened betting competition before settlement.
-- Open/closed event bets are refunded to the original players, then removed.
-- Outcomes and team assignments remain available for configuring the next run.

create or replace function public.admin_reset_competition(p_event_key text)
returns void
language plpgsql
security definer
set search_path=public
as $$
declare
  v_comp public.competitions%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Kun administrator';
  end if;

  select * into v_comp
    from public.competitions
    where event_key=p_event_key
    for update;

  if v_comp.event_key is null or v_comp.kind not in ('individual','team') then
    raise exception 'Ukjent konkurranse';
  end if;
  if v_comp.status not in ('open','closed') then
    raise exception 'Bare åpne eller stengte konkurranser kan nullstilles';
  end if;
  if exists(select 1 from public.competition_results where event_key=p_event_key) then
    raise exception 'Konkurransen har allerede registrerte resultater';
  end if;

  -- The insert is a compensating credit: original betting debits remain in the
  -- ledger so participant profiles keep an accurate audit trail.
  insert into public.ledger(from_player,to_player,amount,reason)
    select null,b.player_id,sum(b.stake)::integer,
      left('Tilbakeført innsats ved nullstilling: '||v_comp.title,250)
    from public.competition_bets b
    where b.event_key=p_event_key
    group by b.player_id
    having sum(b.stake)>0;

  delete from public.competition_bets where event_key=p_event_key;
  update public.competitions set status='draft' where event_key=p_event_key;
end;
$$;

revoke all on function public.admin_reset_competition(text) from public,anon;
grant execute on function public.admin_reset_competition(text) to authenticated;
