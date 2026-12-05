-- Allow agreements to be addressed to Kristian or Daniel as well as players.
-- The existing approval and coin-transfer flow remains unchanged.
create or replace function public.propose_contract(p_other uuid,p_terms text,p_amount integer)
returns void language plpgsql security definer set search_path=public as $$
begin
  if public.my_player_id() is null
     or p_other is null
     or p_other=public.my_player_id()
     or length(trim(coalesce(p_terms,'')))<3
     or p_amount is null
     or p_amount<0 then
    raise exception 'Ugyldig avtale';
  end if;
  if not exists(
    select 1 from public.players
    where id=p_other and role in ('player','admin')
  ) then
    raise exception 'Ukjent motpart';
  end if;
  insert into public.contracts(proposer,counterparty,terms,amount)
  values(public.my_player_id(),p_other,left(trim(p_terms),500),p_amount);
end $$;

revoke all on function public.propose_contract(uuid,text,integer) from public,anon,authenticated;
grant execute on function public.propose_contract(uuid,text,integer) to authenticated;
