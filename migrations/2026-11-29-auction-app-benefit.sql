-- Let admins add custom auction benefits while retaining optional built-in actions.
alter table public.auction_lots add column if not exists app_benefit text not null default '';
alter table public.auction_lots drop constraint if exists auction_lots_privilege_check;
alter table public.auction_lots add constraint auction_lots_privilege_check
  check(privilege in ('extra_challenge','decline_challenge','custom'));

create or replace function public.admin_create_auction_lot(
  p_title text,p_privilege text,p_prize_description text,p_app_benefit text
) returns text language plpgsql security definer set search_path=public as $$
declare v_key text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_title is null or length(trim(p_title))<2 or length(trim(p_title))>120 then
    raise exception 'Skriv inn en tittel på 2 til 120 tegn';
  end if;
  if p_prize_description is null or length(trim(p_prize_description))<2 or length(trim(p_prize_description))>300 then
    raise exception 'Skriv inn en gevinstbeskrivelse på 2 til 300 tegn';
  end if;
  if p_app_benefit is null or length(trim(p_app_benefit))<2 or length(trim(p_app_benefit))>300 then
    raise exception 'Skriv inn en appfordel på 2 til 300 tegn';
  end if;
  if p_privilege is null or p_privilege not in ('extra_challenge','decline_challenge','custom') then
    raise exception 'Velg en gyldig automatisk funksjon';
  end if;
  v_key:='custom-'||replace(gen_random_uuid()::text,'-','');
  insert into public.auction_lots(lot_key,title,privilege,prize_description,app_benefit,status)
    values(v_key,trim(p_title),p_privilege,trim(p_prize_description),trim(p_app_benefit),'draft');
  return v_key;
end $$;
revoke all on function public.admin_create_auction_lot(text,text,text,text) from public,anon,authenticated;
grant execute on function public.admin_create_auction_lot(text,text,text,text) to authenticated;

-- Custom benefits are announced on the auction; built-in privilege delivery remains unchanged.
create or replace function public.admin_settle_auction(p_auction text)
returns text language plpgsql security definer set search_path=public as $$
declare v_lot public.auction_lots%rowtype; v_bid public.bids%rowtype; v_name text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  select * into v_lot from public.auction_lots where lot_key=p_auction for update;
  if v_lot.status<>'closed' then raise exception 'Lukk auksjonen før oppgjør'; end if;
  select * into v_bid from public.bids where auction=p_auction order by amount desc,created_at asc limit 1;
  if v_bid.id is null then raise exception 'Ingen bud'; end if;
  if public.player_balance(v_bid.player_id)<v_bid.amount then raise exception 'Vinneren mangler dekning'; end if;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_bid.player_id,null,v_bid.amount,'Auksjon: '||v_lot.title);
  if v_lot.privilege in ('extra_challenge','decline_challenge') then
    insert into public.player_privileges(player_id,privilege,source_lot) values(v_bid.player_id,v_lot.privilege,v_lot.lot_key);
  end if;
  update public.auction_lots set status='settled',winner_id=v_bid.player_id,winning_bid=v_bid.amount where lot_key=p_auction;
  select display_name into v_name from public.players where id=v_bid.player_id;
  delete from public.bids where auction=p_auction;
  return v_name||' vant «'||v_lot.title||'» for '||v_bid.amount||' mynter';
end $$;
revoke all on function public.admin_settle_auction(text) from public,anon;
grant execute on function public.admin_settle_auction(text) to authenticated;
