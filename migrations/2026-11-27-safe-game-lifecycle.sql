-- Repair the start/end game RPCs after Supabase's safe-update guard rejected
-- unconditional table-wide statements. Running this only replaces function bodies;
-- it does not start, reset, or otherwise change game data.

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
