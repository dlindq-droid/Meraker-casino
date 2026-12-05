-- Roulette has no fixed per-round stake cap. Bets remain limited by the
-- participant's available coin balance. This migration does not modify bets,
-- ledger rows, balances, roulette results, or Cron jobs.

create or replace function public.place_roulette_bets(p_event_key text,p_bets jsonb)
returns integer
language plpgsql
security definer
set search_path=public
as $$
declare
  v_player uuid;
  v_comp public.competitions%rowtype;
  v_item jsonb;
  v_selection text;
  v_stake integer;
  v_odds numeric;
  v_total bigint:=0;
begin
  v_player:=public.my_player_id();
  if v_player is null or public.is_admin() then
    raise exception 'Bare deltakere kan bette';
  end if;
  if p_bets is null or jsonb_typeof(p_bets) is distinct from 'array' or jsonb_array_length(p_bets)=0 then
    raise exception 'Velg minst ett felt';
  end if;

  select * into v_comp
    from public.competitions
    where event_key=p_event_key
    for update;
  if v_comp.event_key is null or v_comp.kind<>'roulette' then
    raise exception 'Ukjent roulettespill';
  end if;
  if v_comp.status<>'open' then
    raise exception 'Roulette-betting er stengt';
  end if;

  for v_item in select value from jsonb_array_elements(p_bets) loop
    v_selection:=v_item->>'selection';
    v_stake:=(v_item->>'stake')::integer;
    if v_selection is null or not (
      v_selection in ('red','black','even','odd','low','high')
      or v_selection ~ '^number:(0|[1-9]|[12][0-9]|3[0-6])$'
      or v_selection ~ '^(dozen|column):[1-3]$'
    ) then
      raise exception 'Ugyldig roulettefelt';
    end if;
    if v_stake is null or v_stake<1 then
      raise exception 'Hver sjetong må være minst 1 mynt';
    end if;
    v_total:=v_total+v_stake;
  end loop;

  -- Earlier bets have already been deducted from the player's balance, so
  -- the current balance is the remaining amount available for this round.
  if public.player_balance(v_player)<v_total then
    raise exception 'Du har ikke nok mynter på saldoen';
  end if;

  for v_item in select value from jsonb_array_elements(p_bets) loop
    v_selection:=v_item->>'selection';
    v_stake:=(v_item->>'stake')::integer;
    v_odds:=case
      when v_selection like 'number:%' then 35
      when v_selection like 'dozen:%' or v_selection like 'column:%' then 2
      else 1
    end;
    insert into public.roulette_bets(
      event_key,round_number,player_id,selection,stake,odds_snapshot
    ) values (
      p_event_key,v_comp.roulette_round_number,v_player,v_selection,v_stake,v_odds
    );
    insert into public.ledger(from_player,to_player,amount,reason)
      values(v_player,null,v_stake,left('Roulette-innsats: '||v_selection,250));
  end loop;

  return v_total::integer;
end;
$$;
