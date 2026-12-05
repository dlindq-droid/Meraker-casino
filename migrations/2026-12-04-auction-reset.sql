begin;

-- Tag each settled auction debit so a reset can remove exactly that row from
-- the player's balance history and the bank graph.
alter table public.ledger
  add column if not exists auction_lot_key text
  references public.auction_lots(lot_key) on delete set null;

create index if not exists ledger_auction_lot_key_idx
  on public.ledger(auction_lot_key)
  where auction_lot_key is not null;

-- Keep settlement behavior, while tagging the winner's debit with its lot.
create or replace function public.admin_settle_auction(p_auction text)
returns text language plpgsql security definer set search_path=public as $$
declare v_lot public.auction_lots%rowtype; v_bid public.bids%rowtype; v_name text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_lot from public.auction_lots where lot_key=p_auction for update;
  if v_lot.lot_key is null then raise exception 'Auksjonen finnes ikke'; end if;
  if v_lot.status<>'closed' then raise exception 'Lukk auksjonen før oppgjør'; end if;
  select * into v_bid from public.bids
    where auction=p_auction order by amount desc,created_at asc limit 1;
  if v_bid.id is null then raise exception 'Ingen bud'; end if;
  if public.player_balance(v_bid.player_id)<v_bid.amount then
    raise exception 'Vinneren mangler dekning';
  end if;

  insert into public.ledger(from_player,to_player,amount,reason,auction_lot_key)
    values(v_bid.player_id,null,v_bid.amount,'Auksjon: '||v_lot.title,v_lot.lot_key);
  if v_lot.privilege in ('extra_challenge','decline_challenge') then
    insert into public.player_privileges(player_id,privilege,source_lot)
      values(v_bid.player_id,v_lot.privilege,v_lot.lot_key);
  end if;
  update public.auction_lots
    set status='settled',winner_id=v_bid.player_id,winning_bid=v_bid.amount
    where lot_key=p_auction;
  select display_name into v_name from public.players where id=v_bid.player_id;
  delete from public.bids where auction=p_auction;
  return v_name||' vant «'||v_lot.title||'» for '||v_bid.amount||' mynter';
end $$;

create or replace function public.admin_reset_auction(p_lot_key text)
returns void language plpgsql security definer set search_path=public as $$
declare v_lot public.auction_lots%rowtype; v_legacy_rows integer; v_legacy_id bigint;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_lot from public.auction_lots where lot_key=p_lot_key for update;
  if v_lot.lot_key is null then raise exception 'Auksjonen finnes ikke'; end if;

  if exists(
    select 1 from public.player_privileges
    where source_lot=p_lot_key and used_at is not null
  ) then
    raise exception 'Fordelen fra denne auksjonen er allerede brukt. Nullstillingen er avbrutt.';
  end if;

  if v_lot.status='settled' then
    delete from public.ledger where auction_lot_key=p_lot_key;
    if not found then
      -- Older settlement rows did not carry the lot key. Remove the matching
      -- debit only when it identifies one unique legacy transaction.
      select count(*),min(id) into v_legacy_rows,v_legacy_id
      from public.ledger
      where auction_lot_key is null
        and from_player=v_lot.winner_id and to_player is null
        and amount=v_lot.winning_bid
        and reason in ('Auksjon: '||v_lot.title,'Auksjon: '||v_lot.lot_key);
      if v_legacy_rows>1 then
        raise exception 'Fant flere like gamle auksjonstrekk. Auksjonen ble ikke nullstilt.';
      elsif v_legacy_rows=1 then
        delete from public.ledger where id=v_legacy_id;
      end if;
    end if;
  end if;

  delete from public.player_privileges where source_lot=p_lot_key;
  delete from public.bids where auction=p_lot_key;
  update public.auction_lots
    set status='draft',winner_id=null,winning_bid=null
    where lot_key=p_lot_key;
end $$;

revoke all on function public.admin_settle_auction(text),public.admin_reset_auction(text)
  from public,anon;
grant execute on function public.admin_settle_auction(text),public.admin_reset_auction(text)
  to authenticated;

commit;
