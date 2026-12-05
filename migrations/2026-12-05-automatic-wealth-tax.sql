-- Automatic hourly wealth tax for the live Meråker Casino game.
-- Runs at :30 Oslo time between 12:30 and 20:30, while the game is live.
-- First place pays last place; second place pays second last place.

create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

create table if not exists public.wealth_tax_config (
  id integer primary key default 1 check (id=1),
  enabled boolean not null default true,
  first_percent numeric(5,2) not null default 10 check (first_percent between 0 and 100),
  second_percent numeric(5,2) not null default 7 check (second_percent between 0 and 100),
  updated_at timestamptz not null default now()
);
insert into public.wealth_tax_config(id,enabled,first_percent,second_percent)
values(1,true,10,7) on conflict(id) do nothing;

create table if not exists public.wealth_tax_runs (
  tax_date date not null,
  tax_hour smallint not null check (tax_hour between 0 and 23),
  first_player_id uuid not null references public.players(id),
  second_player_id uuid not null references public.players(id),
  last_player_id uuid not null references public.players(id),
  second_last_player_id uuid not null references public.players(id),
  first_balance integer not null,
  second_balance integer not null,
  last_balance integer not null,
  second_last_balance integer not null,
  first_percent numeric(5,2) not null,
  second_percent numeric(5,2) not null,
  first_tax integer not null check (first_tax>=0),
  second_tax integer not null check (second_tax>=0),
  created_at timestamptz not null default now(),
  reversed_at timestamptz,
  primary key(tax_date,tax_hour)
);

alter table public.wealth_tax_config enable row level security;
alter table public.wealth_tax_runs enable row level security;
revoke all on public.wealth_tax_config,public.wealth_tax_runs from public,anon,authenticated;
grant select on public.wealth_tax_config,public.wealth_tax_runs to authenticated;
drop policy if exists "wealth tax config admin read" on public.wealth_tax_config;
create policy "wealth tax config admin read" on public.wealth_tax_config
  for select to authenticated using(public.is_admin());
drop policy if exists "wealth tax runs admin read" on public.wealth_tax_runs;
create policy "wealth tax runs admin read" on public.wealth_tax_runs
  for select to authenticated using(public.is_admin());

create or replace function public.apply_scheduled_wealth_tax()
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare
  v_local timestamp without time zone := timezone('Europe/Oslo',clock_timestamp());
  v_ids uuid[];
  v_balances integer[];
  v_count integer;
  v_first_tax integer;
  v_second_tax integer;
  v_first_rate numeric(5,2);
  v_second_rate numeric(5,2);
  v_enabled boolean;
begin
  if extract(minute from v_local)::integer<>30
     or extract(hour from v_local)::integer not between 12 and 20 then return; end if;
  if not exists(select 1 from public.game_lifecycle where id=1 and status='live') then return; end if;

  perform pg_advisory_xact_lock(884291);
  select enabled,first_percent,second_percent
    into v_enabled,v_first_rate,v_second_rate
    from public.wealth_tax_config where id=1 for update;
  if not coalesce(v_enabled,false) then return; end if;

  select count(*) into v_count from public.players where role='player';
  if v_count<4 then return; end if;

  select array_agg(r.id order by r.balance desc,r.display_name asc,r.id asc),
         array_agg(r.balance order by r.balance desc,r.display_name asc,r.id asc)
    into v_ids,v_balances
    from (
      select p.id,p.display_name,
        (coalesce(sum(l.amount) filter(where l.to_player=p.id),0)
         - coalesce(sum(l.amount) filter(where l.from_player=p.id),0))::integer as balance
      from public.players p
      left join public.ledger l on l.to_player=p.id or l.from_player=p.id
      where p.role='player'
      group by p.id,p.display_name
    ) r;

  v_first_tax:=least(greatest(v_balances[1],0),round(greatest(v_balances[1],0)*v_first_rate/100)::integer);
  v_second_tax:=least(greatest(v_balances[2],0),round(greatest(v_balances[2],0)*v_second_rate/100)::integer);

  insert into public.wealth_tax_runs(
    tax_date,tax_hour,first_player_id,second_player_id,last_player_id,second_last_player_id,
    first_balance,second_balance,last_balance,second_last_balance,first_percent,second_percent,first_tax,second_tax
  ) values (
    v_local::date,extract(hour from v_local)::smallint,v_ids[1],v_ids[2],v_ids[v_count],v_ids[v_count-1],
    v_balances[1],v_balances[2],v_balances[v_count],v_balances[v_count-1],v_first_rate,v_second_rate,v_first_tax,v_second_tax
  ) on conflict(tax_date,tax_hour) do nothing;
  if not found then return; end if;

  if v_first_tax>0 then
    insert into public.ledger(from_player,to_player,amount,reason)
    values(v_ids[1],v_ids[v_count],v_first_tax,'Formueskatt · timeavregning · '||to_char(v_local,'HH24:MI'));
  end if;
  if v_second_tax>0 then
    insert into public.ledger(from_player,to_player,amount,reason)
    values(v_ids[2],v_ids[v_count-1],v_second_tax,'Formueskatt · timeavregning · '||to_char(v_local,'HH24:MI'));
  end if;
end $$;

create or replace function public.admin_set_wealth_tax_rates(p_first_percent numeric,p_second_percent numeric)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_first_percent is null or p_first_percent<0 or p_first_percent>100
     or p_second_percent is null or p_second_percent<0 or p_second_percent>100 then
    raise exception 'Satsene må være mellom 0 og 100 prosent';
  end if;
  update public.wealth_tax_config
    set first_percent=p_first_percent,second_percent=p_second_percent,updated_at=now()
    where id=1;
end $$;

create or replace function public.admin_set_wealth_tax_active(p_enabled boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  update public.wealth_tax_config set enabled=p_enabled,updated_at=now() where id=1;
end $$;

create or replace function public.admin_stop_and_reverse_wealth_tax()
returns integer language plpgsql security definer set search_path=public as $$
declare v_run public.wealth_tax_runs%rowtype; v_reversed integer:=0;
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  perform pg_advisory_xact_lock(884291);
  update public.wealth_tax_config set enabled=false,updated_at=now() where id=1;
  for v_run in
    select * from public.wealth_tax_runs where reversed_at is null
    order by tax_date desc,tax_hour desc for update
  loop
    if v_run.first_tax>0 then
      insert into public.ledger(from_player,to_player,amount,reason)
      values(v_run.last_player_id,v_run.first_player_id,v_run.first_tax,'Tilbakeføring formueskatt · timeavregning · '||to_char(v_run.created_at at time zone 'Europe/Oslo','DD.MM HH24:MI'));
    end if;
    if v_run.second_tax>0 then
      insert into public.ledger(from_player,to_player,amount,reason)
      values(v_run.second_last_player_id,v_run.second_player_id,v_run.second_tax,'Tilbakeføring formueskatt · timeavregning · '||to_char(v_run.created_at at time zone 'Europe/Oslo','DD.MM HH24:MI'));
    end if;
    update public.wealth_tax_runs set reversed_at=now()
      where tax_date=v_run.tax_date and tax_hour=v_run.tax_hour;
    v_reversed:=v_reversed+1;
  end loop;
  return v_reversed;
end $$;

revoke all on function public.apply_scheduled_wealth_tax(),public.admin_set_wealth_tax_rates(numeric,numeric),public.admin_set_wealth_tax_active(boolean),public.admin_stop_and_reverse_wealth_tax() from public,anon,authenticated;
grant execute on function public.admin_set_wealth_tax_rates(numeric,numeric),public.admin_set_wealth_tax_active(boolean),public.admin_stop_and_reverse_wealth_tax() to authenticated;

select cron.schedule('meraker-wealth-tax-hourly','* * * * *','select public.apply_scheduled_wealth_tax()');
