-- Remove Eivind from the seven-person test roster and remove his initial game data.
-- Safe to run once against the new test project; all statements are transactional.
begin;

delete from public.competition_bets
where player_id in (select id from public.players where display_name='Eivind' and role='player');
delete from public.competition_team_members
where player_id in (select id from public.players where display_name='Eivind' and role='player');
delete from public.dilemma_members
where player_id in (select id from public.players where display_name='Eivind' and role='player');
delete from public.contracts
where proposer in (select id from public.players where display_name='Eivind' and role='player')
   or counterparty in (select id from public.players where display_name='Eivind' and role='player');
delete from public.bids
where player_id in (select id from public.players where display_name='Eivind' and role='player');
delete from public.ledger
where from_player in (select id from public.players where display_name='Eivind' and role='player')
   or to_player in (select id from public.players where display_name='Eivind' and role='player');
delete from public.competition_results
where outcome_id in (select id from public.competition_outcomes where label='Eivind');
delete from public.competition_bets
where outcome_id in (select id from public.competition_outcomes where label='Eivind');
delete from public.competition_outcomes where label='Eivind';
delete from public.players where display_name='Eivind' and role='player';

commit;
