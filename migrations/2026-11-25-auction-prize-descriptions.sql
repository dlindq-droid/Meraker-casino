-- Add a player-visible prize description to each auction without changing
-- current auction statuses, bids, winners, privileges, or coin balances.
alter table public.auction_lots
  add column if not exists prize_description text not null default '';

update public.auction_lots
set prize_description = case privilege
  when 'extra_challenge' then 'Vinneren får én ekstra mulighet til å utfordre en motstander.'
  when 'decline_challenge' then 'Vinneren kan avslå én utfordring.'
  else ''
end
where prize_description = '';

drop function if exists public.admin_create_auction_lot(text,text);

create function public.admin_create_auction_lot(
  p_title text,
  p_privilege text,
  p_prize_description text
) returns text
language plpgsql security definer set search_path=public as $$
declare v_key text;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_title is null or length(trim(p_title))<2 or length(trim(p_title))>120 then
    raise exception 'Skriv inn en tittel på 2 til 120 tegn';
  end if;
  if p_prize_description is null or length(trim(p_prize_description))<2 or length(trim(p_prize_description))>300 then
    raise exception 'Skriv inn en gevinstbeskrivelse på 2 til 300 tegn';
  end if;
  if p_privilege is null or p_privilege not in ('extra_challenge','decline_challenge') then
    raise exception 'Velg en gyldig appfordel';
  end if;
  v_key:='custom-'||replace(gen_random_uuid()::text,'-','');
  insert into public.auction_lots(lot_key,title,privilege,prize_description,status)
    values(v_key,trim(p_title),p_privilege,trim(p_prize_description),'draft');
  return v_key;
end $$;

revoke all on function public.admin_create_auction_lot(text,text,text) from public,anon;
grant execute on function public.admin_create_auction_lot(text,text,text) to authenticated;
