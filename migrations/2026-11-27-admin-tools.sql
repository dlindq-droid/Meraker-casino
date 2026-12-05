-- Private organizer tools: editable schedule, checklist, and Vandel scoring.

create table if not exists public.admin_schedule(
  id text primary key,
  day_key text not null check(day_key in ('friday','saturday')),
  time_label text not null default '',
  activity text not null,
  details text not null default '',
  sort_order integer not null default 10,
  updated_at timestamptz not null default now()
);
alter table public.admin_schedule enable row level security;
revoke all on public.admin_schedule from public,anon,authenticated;
insert into public.admin_schedule(id,day_key,time_label,activity,details,sort_order) values
('fri-001','friday','18.00–18.15','Ankomst','Innveiing og oppstart av appen.',10),
('fri-002','friday','18.15–19.15','Nachos og informasjon','Nachos og utfyllende informasjon om appen og opplegget. Spørsmål.',20),
('fri-003','friday','19.15–19.40','Hemmelig auksjon I',E'Bud på privilegier og økonomiske fordeler.\n• Utfordre en ekstra gang ×2\n• Avslå en utfordring ×2',30),
('fri-004','friday','20.00–20.45','Vandel','Egen programpost.',40),
('fri-005','friday','20.45–21.00','Pause og betting','Innsatser på kveldens konkurranser.',50),
('fri-006','friday','21.00–21.25','Ledig programpost','',60),
('fri-007','friday','21.25–21.50','Koppetårnet','Bygg det høyeste, stabile tårnet.',70),
('fri-008','friday','21.50–22.45','Jeopardy',E'Fem kategorier med fem spørsmål. Kristian er ansvarlig.\nKategorier: spill, flagg, oppgaver, AI-ansikt og geografi.\nLag på to eller tre.',80),
('fri-009','friday','22.45–23.15','Nattmarked','Dueller og veddemål.',90),
('fri-010','friday','23.15–23.30','Ledig programpost','',100),
('fri-011','friday','23.30 →','Sosial kveld','Fri disposisjon.',110),
('sat-001','saturday','09.00–09.30','Frokost og hemmelig oppdragsavsløring',E'Mulighet for roulette. Utdeling av klesklyper. Ingen offentlig rangering.\nKlesklyper: 20 mynter per klype. Straff: shot.',10),
('sat-002','saturday','09.30–10.00','Roulette og klesklyper','Betting, lån og hemmelige avtaler avklares.',20),
('sat-003','saturday','10.00–10.30','Briefing','Lagfordeling og klargjøring av uteaktivitetene.',30),
('sat-004','saturday','10.30–10.50','Ledig programpost','',40),
('sat-005','saturday','10.50–11.10','Meråker-OL','Lagøvelser fordelt på tre lag à tre personer.',50),
('sat-006','saturday','','Støvelkast','Tre kast mot en definert målsone.',60),
('sat-007','saturday','','Vedbørsen, svampstafett og beregning','Lagene flytter ti vedkubber på tid og konkurrerer om å fylle en flaske med vann ved hjelp av svamp. Betting på alle uteøvelsene?',70),
('sat-008','saturday','12.50–13.00','Risikokonvolutter','Frivillig satsing med mulighet for gevinst eller tap. Deltakerne får vite hva som står på spill.',80),
('sat-009','saturday','13.00–14.45','Badstue og lunsj','Wienerpølser med tilbehør og frivillig badstue.',90),
('sat-010','saturday','14.45–15.05','Hemmelig auksjon II','Budgivning på fordeler i kommende øvelser.',100),
('sat-011','saturday','15.05–15.30','Tidssans og Lego-kommunikasjon','Individuelle oppgaver og lagutfordring.',110),
('sat-012','saturday','15.30–16.30','Norges dummeste','Uforberedte foredrag og eliminasjonsquiz.',120),
('sat-013','saturday','16.30–17.00','Ledig programpost','',130),
('sat-014','saturday','17.00–17.45','Få de andre til å le','Roast, standup, imitasjon, videoklipp eller improvisasjon. 1–2 minutter per deltaker. Ingen fysisk kontakt.',140),
('sat-015','saturday','17.45–17.55','Reserveaktivitet','Gjennomføres dersom tiden tillater det.',150),
('sat-016','saturday','17.55–18.00','Roulette','Siste roulettemulighet før offentliggjøring av formuene.',160),
('sat-017','saturday','18.00–18.20','DEN STORE AVSLØRINGEN','Samtlige deltakeres formuer offentliggjøres, fra niende- til førsteplass.',170),
('sat-018','saturday','18.20–19.15','Middag','Lasagne med tilbehør.',180),
('sat-019','saturday','19.15–19.30','Finalemarkedet','Siste bettingrunde. Legg inn flere detaljer etter middagen.',190),
('sat-020','saturday','19.50–20.15','Ledig programpost','',200),
('sat-021','saturday','20.15–20.40','Den siste risikoen','Frivillig satsing på presisjonsoppgave.',210),
('sat-022','saturday','20.40–21.00','Sluttoppgjør og kåring','Endelig økonomisk oppgjør og kåring av julebordkongen 2026.',220),
('sat-023','saturday','21.00 →','Kongefest','Sosial kveld.',230)
on conflict(id) do nothing;

create or replace function public.admin_schedule_list()
returns table(id text,day_key text,time_label text,activity text,details text,sort_order integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select s.id,s.day_key,s.time_label,s.activity,s.details,s.sort_order from public.admin_schedule s order by s.day_key,s.sort_order,s.time_label;
end $$;
create or replace function public.admin_save_schedule_item(p_id text,p_day_key text,p_time_label text,p_activity text,p_details text,p_sort_order integer)
returns text language plpgsql security definer set search_path=public as $$
declare v_id text:=coalesce(nullif(trim(p_id),''),gen_random_uuid()::text);
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_day_key not in ('friday','saturday') then raise exception 'Velg fredag eller lørdag'; end if;
 if coalesce(trim(p_activity),'')='' or length(trim(p_activity))>160 then raise exception 'Aktiviteten må ha et navn på maks 160 tegn'; end if;
 if length(coalesce(p_time_label,''))>60 or length(coalesce(p_details,''))>2000 then raise exception 'Teksten er for lang'; end if;
 insert into public.admin_schedule(id,day_key,time_label,activity,details,sort_order,updated_at)
 values(v_id,p_day_key,coalesce(trim(p_time_label),''),trim(p_activity),coalesce(p_details,''),coalesce(p_sort_order,10),now())
 on conflict(id) do update set day_key=excluded.day_key,time_label=excluded.time_label,activity=excluded.activity,details=excluded.details,sort_order=excluded.sort_order,updated_at=now();
 return v_id;
end $$;
create or replace function public.admin_delete_schedule_item(p_id text)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 delete from public.admin_schedule where id=p_id;
 if not found then raise exception 'Fant ikke programposten'; end if;
end $$;

create table if not exists public.admin_checklist_items(
  id text primary key,category text not null check(category in ('Ta med','Gjøre')),
  task text not null,done boolean not null default false,sort_order integer not null default 10,
  updated_at timestamptz not null default now()
);
alter table public.admin_checklist_items enable row level security;
revoke all on public.admin_checklist_items from public,anon,authenticated;
insert into public.admin_checklist_items(id,category,task,sort_order) values
('bring-001','Ta med','5 ildfaste former',10),
('bring-002','Ta med','HDMI-overgang fra Mac',20),
('bring-003','Ta med','Kabelen til TV-en',30),
('bring-004','Ta med','Mobil- og Mac-ladere',40),
('bring-005','Ta med','Fyrstikker',50),
('bring-006','Ta med','Kopper, Lego, spiker, svamper, flaske og vedkubber til aktivitetene',60),
('bring-007','Ta med','Støvel, klesklyper og nødvendig utstyr til uteaktivitetene',70),
('do-001','Gjøre','Handle mat til to frokoster',10),
('do-002','Gjøre','Ordne lasagne til alle',20),
('do-003','Gjøre','Ordne nachos til alle',30),
('do-004','Gjøre','Fordele ølhentingen og avklare hvem som bruker Toll-appen',40),
('do-005','Gjøre','Legge inn siste oppgaver, odds og premier i appen',50),
('do-006','Gjøre','Fordele lag og klargjøre uteøvelsene',60),
('do-007','Gjøre','Legge inn hemmelige oppdrag og avklare belønningene',70),
('do-008','Gjøre','Kontrollere maksinnsatser og rouletteoppsett',80),
('do-009','Gjøre','Kontrollere saldoene før spillstart',90),
('do-010','Gjøre','Teste roulette og finalevisning på TV',100)
on conflict(id) do nothing;
create or replace function public.admin_checklist()
returns table(id text,category text,task text,done boolean,sort_order integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select c.id,c.category,c.task,c.done,c.sort_order from public.admin_checklist_items c order by c.category,c.sort_order,c.task;
end $$;
create or replace function public.admin_checklist_set_done(p_id text,p_done boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 update public.admin_checklist_items set done=p_done,updated_at=now() where id=p_id;
 if not found then raise exception 'Fant ikke huskepunktet'; end if;
end $$;
create or replace function public.admin_checklist_add(p_category text,p_task text)
returns text language plpgsql security definer set search_path=public as $$
declare v_id text:=gen_random_uuid()::text; v_sort integer;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_category not in ('Ta med','Gjøre') or coalesce(trim(p_task),'')='' or length(trim(p_task))>300 then raise exception 'Fyll inn kategori og et huskepunkt på maks 300 tegn'; end if;
 select coalesce(max(sort_order),0)+10 into v_sort from public.admin_checklist_items where category=p_category;
 insert into public.admin_checklist_items(id,category,task,sort_order) values(v_id,p_category,trim(p_task),v_sort);
 return v_id;
end $$;
create or replace function public.admin_checklist_delete(p_id text)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 delete from public.admin_checklist_items where id=p_id;
 if not found then raise exception 'Fant ikke huskepunktet'; end if;
end $$;

create table if not exists public.vandel_criteria(
  criterion_key text primary key,section text not null check(section in ('Pluss','Minus')),
  label text not null,note text not null default '',sort_order integer not null,point_value integer not null check(point_value in (-1,1))
);
insert into public.vandel_criteria(criterion_key,section,label,note,sort_order,point_value) values
('fartsbot','Pluss','Fartsbot','',10,1),
('briller','Pluss','Fått briller','',20,1),
('kjaereste','Pluss','Fått seg kjæreste','',30,1),
('samboer','Pluss','Fått seg samboer','',40,1),
('forlovet','Pluss','Forlovet seg','',50,1),
('bolig','Pluss','Kjøpt hus/leilighet','Ikke poeng for bolig kjøpt kun for utleie.',60,1),
('ny_bil','Pluss','Kjøpt seg ny bil','',70,1),
('elbil_bonus','Pluss','Bonus: kjøpt elbil','Ekstrapoeng ved elbil.',80,1),
('miljovalg','Pluss','Bevisst miljøvalg','',90,1),
('sex_partnere','Pluss','Sexpartnere','1 poeng per partner dersom navn kan dokumenteres.',100,1),
('roket_strengen','Pluss','Røket strengen','',110,1),
('barn','Pluss','Fått barn','1 poeng per barn.',120,1),
('hund','Pluss','Fått hund','',130,1),
('barnevogn','Pluss','Kjøpt barnevogn','',140,1),
('sykehus','Pluss','Innlagt på sykehus','',150,1),
('kateter','Pluss','Innlagt kateter','',160,1),
('parkeringsbot','Minus','Parkeringsbot','',170,-1),
('mistet_lappen','Minus','Mistet lappen','',180,-1),
('baksmell','Minus','Baksmell på skatten','',190,-1),
('skattesvindel','Minus','Svindlet på skatten','',200,-1),
('graa_harfarge','Minus','Farget håret på grunn av grå hår','',210,-1),
('katt','Minus','Fått seg katt','',220,-1),
('aksjer','Minus','Investert i aksjer','',230,-1),
('krypto','Minus','Investert i krypto','',240,-1),
('fyllearrest','Minus','Fyllearresten','',250,-1),
('brudd','Minus','Gjort det slutt med dama','',260,-1)
on conflict(criterion_key) do nothing;
alter table public.vandel_criteria enable row level security;
revoke all on public.vandel_criteria from public,anon,authenticated;
create table if not exists public.vandel_scores(
  player_id uuid not null references public.players(id) on delete cascade,
  criterion_key text not null references public.vandel_criteria(criterion_key) on delete cascade,
  points integer not null default 0,updated_at timestamptz not null default now(),updated_by uuid references auth.users(id),
  primary key(player_id,criterion_key)
);
alter table public.vandel_scores enable row level security;
revoke all on public.vandel_scores from public,anon,authenticated;
create or replace function public.admin_vandel_board()
returns table(player_id uuid,display_name text,criterion_key text,section text,criterion_label text,note text,point_value integer,points integer,total_score bigint)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query
 select p.id,p.display_name,c.criterion_key,c.section,c.label,c.note,c.point_value,coalesce(s.points,0),sum(coalesce(s.points,0)) over(partition by p.id)
 from public.players p cross join public.vandel_criteria c
 left join public.vandel_scores s on s.player_id=p.id and s.criterion_key=c.criterion_key
 where p.role in ('player','admin')
 order by sum(coalesce(s.points,0)) over(partition by p.id) desc,p.display_name,c.sort_order;
end $$;
create or replace function public.admin_adjust_vandel(p_player_id uuid,p_criterion_key text,p_delta integer)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 if p_delta not in (-1,1) then raise exception 'Endringen må være pluss eller minus ett poeng'; end if;
 if not exists(select 1 from public.players where id=p_player_id and role in ('player','admin')) then raise exception 'Ukjent deltaker'; end if;
 if not exists(select 1 from public.vandel_criteria where criterion_key=p_criterion_key) then raise exception 'Ukjent Vandel-punkt'; end if;
 insert into public.vandel_scores(player_id,criterion_key,points,updated_by) values(p_player_id,p_criterion_key,p_delta,auth.uid())
 on conflict(player_id,criterion_key) do update set points=public.vandel_scores.points+excluded.points,updated_at=now(),updated_by=auth.uid();
end $$;

revoke all on function public.admin_schedule_list(),public.admin_save_schedule_item(text,text,text,text,text,integer),public.admin_delete_schedule_item(text),public.admin_checklist(),public.admin_checklist_set_done(text,boolean),public.admin_checklist_add(text,text),public.admin_checklist_delete(text),public.admin_vandel_board(),public.admin_adjust_vandel(uuid,text,integer) from public,anon;
grant execute on function public.admin_schedule_list(),public.admin_save_schedule_item(text,text,text,text,text,integer),public.admin_delete_schedule_item(text),public.admin_checklist(),public.admin_checklist_set_done(text,boolean),public.admin_checklist_add(text,text),public.admin_checklist_delete(text),public.admin_vandel_board(),public.admin_adjust_vandel(uuid,text,integer) to authenticated;

-- One-button event lifecycle. Configuration (competitions, odds, teams, missions,
-- auctions, schedule, checklist and weight history) survives a new start.
create table if not exists public.game_lifecycle(
  id integer primary key default 1 check(id=1),
  status text not null default 'setup' check(status in ('setup','live','finished')),
  started_at timestamptz,
  ended_at timestamptz,
  champion_id uuid references public.players(id),
  champion_name text,
  final_balance integer,
  final_standings jsonb,
  updated_at timestamptz not null default now()
);
insert into public.game_lifecycle(id,status) values(1,'setup') on conflict(id) do nothing;
alter table public.game_lifecycle enable row level security;
revoke all on public.game_lifecycle from public,anon,authenticated;

-- Closing a game records a terminal state for pending wagers and duels.
alter table public.challenge_matches drop constraint if exists challenge_matches_status_check;
alter table public.challenge_matches add constraint challenge_matches_status_check
  check(status in ('pending','accepted','waived','completed','cancelled'));
alter table public.dice_duels drop constraint if exists dice_duels_status_check;
alter table public.dice_duels add constraint dice_duels_status_check
  check(status in ('pending','accepted','settled','declined','cancelled'));

create or replace function public.game_is_live()
returns boolean language sql stable security definer set search_path=public as $$
 -- Setup is a trial period: participants can test the app before the admin
 -- start button clears all trial activity. Only a finished game is locked.
 select coalesce((select status<>'finished' from public.game_lifecycle where id=1),true)
$$;
revoke all on function public.game_is_live() from public,anon,authenticated;

create or replace function public.game_phase()
returns text language plpgsql stable security definer set search_path=public as $$
declare v_status text;
begin
 if auth.uid() is null then raise exception 'Logg inn først'; end if;
 select status into v_status from public.game_lifecycle where id=1;
 return coalesce(v_status,'setup');
end $$;

create or replace function public.admin_game_overview()
returns table(status text,started_at timestamptz,ended_at timestamptz,champion_id uuid,champion_name text,final_balance integer,final_standings jsonb)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 return query select g.status,g.started_at,g.ended_at,g.champion_id,g.champion_name,g.final_balance,g.final_standings from public.game_lifecycle g where g.id=1;
end $$;

create or replace function public.guard_live_game_action()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(884291);
 if not public.game_is_live() then raise exception 'Spillet er ikke åpent for aktivitet nå'; end if;
 return new;
end $$;
revoke all on function public.guard_live_game_action() from public,anon,authenticated;

drop trigger if exists game_live_guard_ledger on public.ledger;
create trigger game_live_guard_ledger before insert or update on public.ledger for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_bids on public.bids;
create trigger game_live_guard_bids before insert or update on public.bids for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_contracts on public.contracts;
create trigger game_live_guard_contracts before insert or update on public.contracts for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_challenges on public.challenge_matches;
create trigger game_live_guard_challenges before insert or update on public.challenge_matches for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_dice_duels on public.dice_duels;
create trigger game_live_guard_dice_duels before insert or update on public.dice_duels for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_mission_guesses on public.secret_mission_guesses;
create trigger game_live_guard_mission_guesses before insert or update on public.secret_mission_guesses for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_competition_results on public.competition_results;
create trigger game_live_guard_competition_results before insert or update on public.competition_results for each row execute function public.guard_live_game_action();
drop trigger if exists game_live_guard_roulette_results on public.roulette_results;
create trigger game_live_guard_roulette_results before insert or update on public.roulette_results for each row execute function public.guard_live_game_action();

create or replace function public.admin_start_game()
returns void language plpgsql security definer set search_path=public as $$
declare v_status text;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 perform pg_advisory_xact_lock(884291);
 select status into v_status from public.game_lifecycle where id=1 for update;
 if v_status='live' then raise exception 'Spillet er allerede i gang'; end if;
 -- Set live inside this transaction so the guard allows the reset credits.
 update public.game_lifecycle set status='live',started_at=now(),ended_at=null,champion_id=null,champion_name=null,final_balance=null,final_standings=null,updated_at=now() where id=1;
 delete from public.challenge_bets where true;
 delete from public.challenge_matches where true;
 delete from public.dice_duels where true;
 delete from public.contracts where true;
 delete from public.bids where true;
 delete from public.competition_results where true;
 delete from public.competition_bets where true;
 delete from public.roulette_results where true;
 delete from public.roulette_bets where true;
 delete from public.player_privileges where true;
 delete from public.ledger where true;
 insert into public.ledger(from_player,to_player,amount,reason)
   select null,p.id,150,'Startsaldo · spillstart' from public.players p where p.role in ('player','admin');
 update public.competitions set status='draft',roulette_round_number=1 where true;
 update public.auction_lots set status='draft',winner_id=null,winning_bid=null where true;
 update public.secret_missions set completed=false,award_coins=0,awarded_at=null where true;
 delete from public.secret_mission_guesses where true;
 update public.secret_mission_config set guessing_open=false where id=1;
 update public.game_settings set revealed=false,reveal_count=0 where id=1;
 delete from public.vandel_scores where true;
 update public.award_visibility set is_open=false,updated_at=now() where award_key='king';
end $$;

create or replace function public.admin_end_game()
returns void language plpgsql security definer set search_path=public as $$
declare v_status text; v_standings jsonb; v_champion uuid; v_name text; v_balance integer;
begin
 if not public.is_admin() then raise exception 'Kun administrator'; end if;
 perform pg_advisory_xact_lock(884291);
 select status into v_status from public.game_lifecycle where id=1 for update;
 if v_status<>'live' then raise exception 'Bare et aktivt spill kan avsluttes'; end if;
 -- Return stakes from any unplayed ordinary competition.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.player_id,sum(b.stake)::integer,'Innsats refundert · spillet ble avsluttet'
 from public.competition_bets b where not exists(select 1 from public.competition_results r where r.event_key=b.event_key)
 group by b.player_id having sum(b.stake)>0;
 delete from public.competition_bets b where not exists(select 1 from public.competition_results r where r.event_key=b.event_key);
 -- Return roulette stakes from rounds that have no recorded result.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.player_id,sum(b.stake)::integer,'Roulette-innsats refundert · spillet ble avsluttet'
 from public.roulette_bets b where not exists(select 1 from public.roulette_results r where r.event_key=b.event_key and r.round_number=b.round_number)
 group by b.player_id having sum(b.stake)>0;
 delete from public.roulette_bets b where not exists(select 1 from public.roulette_results r where r.event_key=b.event_key and r.round_number=b.round_number);
 -- Return unresolved challenge stakes and side bets.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,m.challenger_id,m.offered_stake,'Challenge-innsats refundert · spillet ble avsluttet'
 from public.challenge_matches m where m.status='pending' and m.offered_stake>0;
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,p.player_id,m.matched_stake,'Challenge-innsats refundert · spillet ble avsluttet'
 from public.challenge_matches m cross join lateral (values(m.challenger_id),(m.opponent_id)) p(player_id)
 where m.status='accepted' and m.matched_stake>0;
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,b.bettor_id,b.stake,'Challenge-sidebet refundert · spillet ble avsluttet'
 from public.challenge_bets b join public.challenge_matches m on m.id=b.challenge_id
 where m.status='accepted' and not b.settled;
 update public.challenge_bets b set settled=true where not b.settled and exists(select 1 from public.challenge_matches m where m.id=b.challenge_id and m.status='accepted');
 update public.challenge_matches set status='cancelled' where status in ('pending','accepted');
 -- Pending dice challenges have no locked coins; accepted but unrolled duels are refunded.
 insert into public.ledger(from_player,to_player,amount,reason)
 select null,p.player_id,d.stake,'Terningsduell refundert · spillet ble avsluttet'
 from public.dice_duels d cross join lateral (values(d.challenger_id),(d.opponent_id)) p(player_id)
 where d.status='accepted';
 update public.dice_duels set status='cancelled' where status in ('pending','accepted');
 update public.contracts set status='broken' where status in ('proposed','accepted');
 delete from public.bids where true;
 update public.auction_lots set status='closed' where status='open';
 update public.competitions set status='closed' where status='open';
 update public.challenge_activities set is_active=false,updated_at=now() where true;
 update public.secret_mission_config set guessing_open=false where id=1;
 -- Freeze the final table to regular participants; administrators can show it on the finale screen.
 with balances as (
   select p.id,p.display_name,coalesce(sum(case when l.to_player=p.id then l.amount when l.from_player=p.id then -l.amount else 0 end),0)::integer balance
   from public.players p left join public.ledger l on l.to_player=p.id or l.from_player=p.id
   where p.role='player' group by p.id,p.display_name
 ), ranked as (
   select b.*,rank() over(order by b.balance desc) place from balances b
 )
 select jsonb_agg(jsonb_build_object('place',r.place,'player_id',r.id,'display_name',r.display_name,'balance',r.balance) order by r.place,r.display_name),
   (array_agg(r.id order by r.place,r.display_name))[1],
   string_agg(r.display_name,', ' order by r.display_name) filter(where r.place=1),
   max(r.balance) filter(where r.place=1)
 into v_standings,v_champion,v_name,v_balance from ranked r;
 if v_champion is null then raise exception 'Fant ingen spillere å kåre'; end if;
 update public.game_settings set revealed=false,reveal_count=0 where id=1;
 -- The crown is recorded at the finale; whether players can see its leader
 -- remains controlled by the existing per-award visibility switch.
 update public.game_lifecycle set status='finished',ended_at=now(),champion_id=v_champion,champion_name=v_name,final_balance=v_balance,final_standings=v_standings,updated_at=now() where id=1;
end $$;

revoke all on function public.game_phase(),public.admin_game_overview(),public.admin_start_game(),public.admin_end_game() from public,anon,authenticated;
grant execute on function public.game_phase(),public.admin_game_overview(),public.admin_start_game(),public.admin_end_game() to authenticated;
