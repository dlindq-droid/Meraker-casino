-- Participant weight history. Public group history is available only to
-- signed-in Meråker Casino users; each profile gets only its own records.

create table if not exists public.participant_weights(
  player_id uuid not null references public.players(id) on delete cascade,
  year smallint not null check(year in (2015,2016,2017,2019,2022,2023,2025,2026)),
  weight_kg numeric(5,1) not null check(weight_kg between 30 and 250),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key(player_id,year)
);
alter table public.participant_weights enable row level security;
revoke all on public.participant_weights from public,anon,authenticated;

create or replace function public.my_weight_history()
returns table(year smallint,weight_kg numeric)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null or public.my_player_id() is null then
    raise exception 'Logg inn først';
  end if;
  return query
    select w.year,w.weight_kg::numeric
    from public.participant_weights w
    where w.player_id=public.my_player_id()
    order by w.year;
end $$;
revoke all on function public.my_weight_history() from public,anon;
grant execute on function public.my_weight_history() to authenticated;

create or replace function public.group_weight_history()
returns table(display_name text,year smallint,weight_kg numeric)
language plpgsql stable security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Logg inn først'; end if;
  return query
    select p.display_name,w.year,w.weight_kg::numeric
    from public.participant_weights w
    join public.players p on p.id=w.player_id
    where p.display_name in ('Adrian','Magnus','Andreas','Petter W','Petter S','Edvard','Bendik','Daniel')
      and p.role in ('player','admin')
    order by p.display_name,w.year;
end $$;
revoke all on function public.group_weight_history() from public,anon;
grant execute on function public.group_weight_history() to authenticated;

create or replace function public.admin_upsert_weight(p_player_id uuid,p_year smallint,p_weight_kg numeric)
returns void
language plpgsql
security definer
set search_path=public
as $$
begin
  if not public.is_admin() then raise exception 'Kun administrator'; end if;
  if p_year not in (2015,2016,2017,2019,2022,2023,2025,2026) then
    raise exception 'Ugyldig måleår';
  end if;
  if p_weight_kg is null or p_weight_kg<30 or p_weight_kg>250 then
    raise exception 'Vekten må være mellom 30 og 250 kg';
  end if;
  if not exists(
    select 1 from public.players p
    where p.id=p_player_id
      and p.display_name in ('Adrian','Magnus','Andreas','Petter W','Petter S','Edvard','Bendik','Daniel')
      and p.role in ('player','admin')
  ) then raise exception 'Ukjent deltaker'; end if;
  insert into public.participant_weights(player_id,year,weight_kg,updated_by)
    values(p_player_id,p_year,round(p_weight_kg,1),auth.uid())
    on conflict(player_id,year) do update set
      weight_kg=excluded.weight_kg,updated_at=now(),updated_by=auth.uid();
end $$;
revoke all on function public.admin_upsert_weight(uuid,smallint,numeric) from public,anon;
grant execute on function public.admin_upsert_weight(uuid,smallint,numeric) to authenticated;

-- Historical measurements supplied by the organizers. Mins and former
-- participants are intentionally excluded; 2025/2026 can be entered or
-- corrected by either administrator in the app.
with supplied(display_name,year,weight_kg) as (values
  ('Daniel',2015,84.8),('Daniel',2019,89.2),('Daniel',2022,91.9),('Daniel',2023,88.0),
  ('Bendik',2015,82.6),('Bendik',2019,82.3),('Bendik',2022,81.2),('Bendik',2023,81.0),
  ('Adrian',2015,92.8),('Adrian',2019,96.0),('Adrian',2022,101.0),('Adrian',2023,100.0),
  ('Magnus',2015,111.0),('Magnus',2019,103.1),('Magnus',2022,102.2),('Magnus',2023,106.0),
  ('Petter W',2015,93.7),('Petter W',2019,88.8),('Petter W',2022,91.0),('Petter W',2023,94.0),
  ('Andreas',2015,81.9),('Andreas',2019,89.4),('Andreas',2022,89.1),('Andreas',2023,87.0),
  ('Petter S',2015,121.0),('Petter S',2019,126.0),('Petter S',2022,79.1),('Petter S',2023,79.0),
  ('Edvard',2023,92.8),('Edvard',2025,93.0)
)
insert into public.participant_weights(player_id,year,weight_kg)
select p.id,s.year,s.weight_kg from supplied s
join public.players p on p.display_name=s.display_name and p.role in ('player','admin')
on conflict(player_id,year) do nothing;
