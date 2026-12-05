-- Player-to-player dice duels. Stakes are matched, with no fixed max: each
-- player can only accept a stake that fits their current coin balance.
create table if not exists public.dice_duels(
  id uuid primary key default gen_random_uuid(),
  challenger_id uuid not null references public.players(id),
  opponent_id uuid not null references public.players(id),
  stake integer not null check(stake>0),
  status text not null default 'pending' check(status in ('pending','accepted','settled','declined')),
  challenger_die_one smallint check(challenger_die_one between 1 and 6),
  challenger_die_two smallint check(challenger_die_two between 1 and 6),
  opponent_die_one smallint check(opponent_die_one between 1 and 6),
  opponent_die_two smallint check(opponent_die_two between 1 and 6),
  winner_id uuid references public.players(id),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  settled_at timestamptz,
  check(challenger_id<>opponent_id),
  check((status='settled' and challenger_die_one is not null and challenger_die_two is not null and opponent_die_one is not null and opponent_die_two is not null) or (status<>'settled' and challenger_die_one is null and challenger_die_two is null and opponent_die_one is null and opponent_die_two is null))
);
create index if not exists dice_duels_challenger_created_idx on public.dice_duels(challenger_id,created_at desc);
create index if not exists dice_duels_opponent_created_idx on public.dice_duels(opponent_id,created_at desc);
alter table public.dice_duels enable row level security;
revoke all on public.dice_duels from public,anon,authenticated;
grant select on public.dice_duels to authenticated;
drop policy if exists "duel parties or admin" on public.dice_duels;
create policy "duel parties or admin" on public.dice_duels for select to authenticated
  using(public.is_admin() or challenger_id=public.my_player_id() or opponent_id=public.my_player_id());

create or replace function public.random_dice_face()
returns smallint language plpgsql volatile security definer set search_path=public as $$
declare v_byte integer;
begin
  loop
    v_byte:=get_byte(extensions.gen_random_bytes(1),0);
    if v_byte<252 then return (v_byte%6)+1; end if;
  end loop;
end $$;
revoke all on function public.random_dice_face() from public,anon,authenticated;

create or replace function public.create_dice_duel(p_opponent uuid,p_stake integer)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_id uuid;
begin
  v_player:=public.my_player_id();
  if v_player is null then raise exception 'Logg inn før du utfordrer'; end if;
  if p_opponent is null or p_opponent=v_player or not exists(select 1 from public.players where id=p_opponent) then raise exception 'Velg en annen spiller'; end if;
  if p_stake is null or p_stake<1 then raise exception 'Innsatsen må være minst 1 mynt'; end if;
  if public.player_balance(v_player)<p_stake then raise exception 'Du har ikke nok mynter til innsatsen'; end if;
  insert into public.dice_duels(challenger_id,opponent_id,stake) values(v_player,p_opponent,p_stake) returning id into v_id;
  return v_id;
end $$;

create or replace function public.respond_dice_duel(p_id uuid,p_accept boolean)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_duel public.dice_duels%rowtype; v_challenger_balance integer; v_opponent_balance integer;
begin
  v_player:=public.my_player_id();
  if v_player is null then raise exception 'Logg inn før du svarer'; end if;
  select * into v_duel from public.dice_duels where id=p_id for update;
  if v_duel.id is null or v_duel.opponent_id<>v_player or v_duel.status<>'pending' then raise exception 'Utfordringen finnes ikke eller venter ikke på deg'; end if;
  if not p_accept then update public.dice_duels set status='declined' where id=p_id; return; end if;
  perform pg_advisory_xact_lock(884291);
  select coalesce(sum(case when to_player=v_duel.challenger_id then amount when from_player=v_duel.challenger_id then -amount else 0 end),0)::integer
    into v_challenger_balance from public.ledger where to_player=v_duel.challenger_id or from_player=v_duel.challenger_id;
  select coalesce(sum(case when to_player=v_duel.opponent_id then amount when from_player=v_duel.opponent_id then -amount else 0 end),0)::integer
    into v_opponent_balance from public.ledger where to_player=v_duel.opponent_id or from_player=v_duel.opponent_id;
  if v_challenger_balance<v_duel.stake then raise exception 'Utfordreren har ikke lenger nok mynter'; end if;
  if v_opponent_balance<v_duel.stake then raise exception 'Du har ikke nok mynter til å matche innsatsen'; end if;
  insert into public.ledger(from_player,to_player,amount,reason) values(v_duel.challenger_id,null,v_duel.stake,'Terningsduell · innsats');
  insert into public.ledger(from_player,to_player,amount,reason) values(v_duel.opponent_id,null,v_duel.stake,'Terningsduell · innsats');
  update public.dice_duels set status='accepted',accepted_at=now() where id=p_id;
end $$;

create or replace function public.roll_dice_duel(p_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_player uuid; v_duel public.dice_duels%rowtype; v_winner uuid; v_challenger_sum integer; v_opponent_sum integer;
  v_c1 smallint; v_c2 smallint; v_o1 smallint; v_o2 smallint;
begin
  v_player:=public.my_player_id();
  select * into v_duel from public.dice_duels where id=p_id for update;
  if v_duel.id is null or v_duel.status<>'accepted' then raise exception 'Duellen er ikke klar til kast'; end if;
  if not public.is_admin() and (v_player is null or (v_player<>v_duel.challenger_id and v_player<>v_duel.opponent_id)) then raise exception 'Bare duellens spillere eller arrangørene kan kaste'; end if;
  v_c1:=public.random_dice_face(); v_c2:=public.random_dice_face();
  v_o1:=public.random_dice_face(); v_o2:=public.random_dice_face();
  v_challenger_sum:=v_c1+v_c2; v_opponent_sum:=v_o1+v_o2;
  if v_challenger_sum>v_opponent_sum then v_winner:=v_duel.challenger_id;
  elsif v_opponent_sum>v_challenger_sum then v_winner:=v_duel.opponent_id;
  else v_winner:=null;
  end if;
  if v_winner is null then
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_duel.challenger_id,v_duel.stake,'Terningsduell · innsats returnert');
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_duel.opponent_id,v_duel.stake,'Terningsduell · innsats returnert');
  else
    insert into public.ledger(from_player,to_player,amount,reason) values(null,v_winner,v_duel.stake*2,'Terningsduell · vunnet pott');
  end if;
  update public.dice_duels set status='settled',challenger_die_one=v_c1,challenger_die_two=v_c2,
    opponent_die_one=v_o1,opponent_die_two=v_o2,winner_id=v_winner,settled_at=now() where id=p_id;
end $$;

revoke all on function public.create_dice_duel(uuid,integer),public.respond_dice_duel(uuid,boolean),public.roll_dice_duel(uuid) from public,anon;
grant execute on function public.create_dice_duel(uuid,integer),public.respond_dice_duel(uuid,boolean),public.roll_dice_duel(uuid) to authenticated;
