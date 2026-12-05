-- One-time transaction-history reset for Meråker Casino.
-- Destructive: clears the ledger, then re-seeds every account with 150 coins.
-- Game definitions, bets, results, duels, missions, and auction setup are kept.

begin;
select pg_advisory_xact_lock(884291);
delete from public.ledger;
insert into public.ledger(from_player,to_player,amount,reason)
select null,id,150,'Startsaldo · ny spillstart'
from public.players
where role in ('player','admin');
commit;
