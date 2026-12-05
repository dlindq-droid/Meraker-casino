-- Admins can add custom auction names and remove empty draft/closed lots.
-- The existing highest-bid settlement flow and supported privileges are kept.
create or replace function public.admin_create_auction_lot(p_title text,p_privilege text)
returns text language plpgsql security definer set search_path=public as $$
declare v_key text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_title is null or length(trim(p_title))<2 or length(trim(p_title))>120 then
    raise exception 'Skriv inn en tittel på 2 til 120 tegn';
  end if;
  if p_privilege not in ('extra_challenge','decline_challenge') then
    raise exception 'Velg en gyldig auksjonsgevinst';
  end if;
  v_key:='custom-'||replace(gen_random_uuid()::text,'-','');
  insert into public.auction_lots(lot_key,title,privilege,status)
    values(v_key,trim(p_title),p_privilege,'draft');
  return v_key;
end $$;

create or replace function public.admin_delete_auction_lot(p_lot_key text)
returns void language plpgsql security definer set search_path=public as $$
declare v_lot public.auction_lots%rowtype;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  select * into v_lot from public.auction_lots where lot_key=p_lot_key for update;
  if v_lot.lot_key is null then raise exception 'Auksjonen finnes ikke'; end if;
  if v_lot.status not in ('draft','closed') then
    raise exception 'Bare auksjoner som ikke er åpne eller avgjort kan slettes';
  end if;
  if exists(select 1 from public.bids where auction=p_lot_key) then
    raise exception 'Auksjonen har bud og kan ikke slettes';
  end if;
  if exists(select 1 from public.player_privileges where source_lot=p_lot_key) then
    raise exception 'Auksjonen har allerede gitt en gevinst og kan ikke slettes';
  end if;
  delete from public.auction_lots where lot_key=p_lot_key;
end $$;

revoke all on function public.admin_create_auction_lot(text,text),public.admin_delete_auction_lot(text) from public,anon;
grant execute on function public.admin_create_auction_lot(text,text),public.admin_delete_auction_lot(text) to authenticated;
