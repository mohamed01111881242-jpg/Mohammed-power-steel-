-- Maaref Sports community competitions, teams, captaincy and QR invitations.
-- This is a separate fail-closed feature from sports facility bookings.
-- Migration version 20270101130100 is intentionally unique across the migration chain.
insert into public.platform_feature_controls(feature_key,enabled,message)
values ('sports_community',false,'الدوريات والبطولات الرياضية قيد الاختبار')
on conflict(feature_key) do nothing;

create table if not exists public.sports_competitions (
 id uuid primary key default gen_random_uuid(),
 title text not null check (char_length(trim(title)) between 3 and 120),
 description text not null default '',
 sport_type text not null check (sport_type in ('football','padel','tennis','basketball','volleyball','other')),
 format text not null default 'league' check (format in ('league','knockout','friendly')),
 city text not null,
 venue_name text not null default '',
 starts_at timestamptz not null,
 ends_at timestamptz,
 team_size integer not null default 5 check (team_size between 1 and 30),
 max_teams integer not null default 16 check (max_teams between 2 and 128),
 status text not null default 'draft' check (status in ('draft','open','locked','completed','cancelled')),
 organizer_user_id uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check (ends_at is null or ends_at>starts_at)
);
create index if not exists sports_competitions_public_idx on public.sports_competitions(status,city,starts_at);

create table if not exists public.sports_teams (
 id uuid primary key default gen_random_uuid(),
 competition_id uuid not null references public.sports_competitions(id) on delete cascade,
 name text not null check (char_length(trim(name)) between 2 and 80),
 captain_user_id uuid not null references auth.users(id) on delete restrict,
 invite_code uuid not null unique default gen_random_uuid(),
 created_at timestamptz not null default now(),
 unique(competition_id,name),
 unique(competition_id,captain_user_id)
);
create index if not exists sports_teams_competition_idx on public.sports_teams(competition_id,created_at);

create table if not exists public.sports_team_members (
 team_id uuid not null references public.sports_teams(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 role text not null default 'player' check (role in ('captain','player')),
 joined_at timestamptz not null default now(),
 primary key(team_id,user_id)
);
create index if not exists sports_team_members_user_idx on public.sports_team_members(user_id,joined_at desc);

create table if not exists public.sports_matches (
 id uuid primary key default gen_random_uuid(),
 competition_id uuid not null references public.sports_competitions(id) on delete cascade,
 home_team_id uuid not null references public.sports_teams(id) on delete restrict,
 away_team_id uuid not null references public.sports_teams(id) on delete restrict,
 starts_at timestamptz not null,
 venue_name text not null default '',
 status text not null default 'scheduled' check (status in ('scheduled','live','completed','cancelled')),
 home_score integer check (home_score is null or home_score>=0),
 away_score integer check (away_score is null or away_score>=0),
 updated_by uuid references auth.users(id) on delete set null,
 updated_at timestamptz not null default now(),
 check(home_team_id<>away_team_id),
 check((status='completed' and home_score is not null and away_score is not null) or status<>'completed')
);
create index if not exists sports_matches_competition_idx on public.sports_matches(competition_id,starts_at);

alter table public.sports_competitions enable row level security;
alter table public.sports_teams enable row level security;
alter table public.sports_team_members enable row level security;
alter table public.sports_matches enable row level security;
revoke all on public.sports_competitions,public.sports_teams,public.sports_team_members,public.sports_matches from public,anon,authenticated;

create or replace function public.sports_community_is_admin()
returns boolean language sql stable security definer set search_path=''
as $function$ select auth.uid() is not null and exists(
  select 1 from public.platform_admins a where a.user_id=auth.uid()
 );
$function$;
revoke all on function public.sports_community_is_admin() from public,anon;
grant execute on function public.sports_community_is_admin() to authenticated;

create or replace function public.sports_community_require_enabled()
returns void language plpgsql stable security definer set search_path=''
as $$
begin
 if not public.platform_feature_is_enabled('sports_community') then
  raise exception 'Sports community is currently unavailable' using errcode='55000';
 end if;
end $$;
revoke all on function public.sports_community_require_enabled() from public,anon,authenticated;
grant execute on function public.sports_community_require_enabled() to authenticated;

create or replace function public.sports_community_list_competitions(p_city text default null,p_sport text default null)
returns table(id uuid,title text,description text,sport_type text,format text,city text,venue_name text,starts_at timestamptz,ends_at timestamptz,team_size integer,max_teams integer,status text,team_count bigint)
language plpgsql stable security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 return query select c.id,c.title,c.description,c.sport_type,c.format,c.city,c.venue_name,c.starts_at,c.ends_at,c.team_size,c.max_teams,c.status,
  (select count(*) from public.sports_teams t where t.competition_id=c.id)
 from public.sports_competitions c
 where (c.status in ('open','locked','completed') or exists(select 1 from public.platform_admins a where a.user_id=auth.uid()))
 and (p_city is null or c.city ilike '%'||p_city||'%')
 and (p_sport is null or c.sport_type=p_sport)
 order by c.starts_at,c.id;
end $$;

create or replace function public.sports_admin_create_competition(
 p_title text,p_description text,p_sport_type text,p_format text,p_city text,p_venue_name text,
 p_starts_at timestamptz,p_ends_at timestamptz,p_team_size integer,p_max_teams integer,p_open boolean default false
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if not public.platform_feature_is_enabled('sports_community') then
  raise exception 'Sports community is currently unavailable' using errcode='55000';
 end if;
 insert into public.sports_competitions(title,description,sport_type,format,city,venue_name,starts_at,ends_at,team_size,max_teams,status,organizer_user_id)
 values(trim(p_title),coalesce(p_description,''),p_sport_type,p_format,trim(p_city),coalesce(p_venue_name,''),p_starts_at,p_ends_at,p_team_size,p_max_teams,
 case when p_open then 'open' else 'draft' end,auth.uid()) returning id into v_id;
 return v_id;
end $$;

create or replace function public.sports_team_create(p_competition_id uuid,p_team_name text)
returns table(team_id uuid,invite_code uuid)
language plpgsql security definer set search_path=''
as $$
declare v_team public.sports_teams%rowtype; v_size integer; v_count integer; v_status text;
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select c.team_size,c.status,c.max_teams into v_size,v_status,v_count from public.sports_competitions c where c.id=p_competition_id for update;
 if not found or v_status<>'open' then raise exception 'Competition is not open for registration' using errcode='55000'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_competition_id::text||':'||auth.uid()::text,0));
 if exists(select 1 from public.sports_team_members m join public.sports_teams t on t.id=m.team_id where t.competition_id=p_competition_id and m.user_id=auth.uid()) then raise exception 'You already belong to a team in this competition' using errcode='23505'; end if;
 if (select count(*) from public.sports_teams t where t.competition_id=p_competition_id)>=v_count then
  raise exception 'Competition team limit reached' using errcode='23514';
 end if;
 insert into public.sports_teams(competition_id,name,captain_user_id)
 values(p_competition_id,trim(p_team_name),auth.uid()) returning * into v_team;
 insert into public.sports_team_members(team_id,user_id,role) values(v_team.id,auth.uid(),'captain');
 return query select v_team.id,v_team.invite_code;
end $$;

create or replace function public.sports_team_join_by_qr(p_invite_code uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_team public.sports_teams%rowtype; v_status text; v_size integer; v_members integer;
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select t.* into v_team from public.sports_teams t where t.invite_code=p_invite_code for update;
 if not found then raise exception 'Invalid team invitation' using errcode='22023'; end if;
 select c.status,c.team_size into v_status,v_size from public.sports_competitions c where c.id=v_team.competition_id;
 if v_status<>'open' then raise exception 'Competition registration is closed' using errcode='55000'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_team.competition_id::text||':'||auth.uid()::text,0));
 if exists(select 1 from public.sports_team_members m join public.sports_teams t on t.id=m.team_id where t.competition_id=v_team.competition_id and m.user_id=auth.uid()) then
  raise exception 'You already belong to a team in this competition' using errcode='23505';
 end if;
 select count(*) into v_members from public.sports_team_members m where m.team_id=v_team.id;
 if v_members>=v_size then raise exception 'Team is full' using errcode='23514'; end if;
 insert into public.sports_team_members(team_id,user_id,role) values(v_team.id,auth.uid(),'player');
 return v_team.id;
end $$;

create or replace function public.sports_team_remove_member(p_team_id uuid,p_user_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 if not exists(select 1 from public.sports_teams t where t.id=p_team_id and t.captain_user_id=auth.uid()) then
  raise exception 'Team captain access required' using errcode='42501';
 end if;
 if p_user_id=auth.uid() then raise exception 'Captain cannot remove themselves' using errcode='23514'; end if;
 delete from public.sports_team_members where team_id=p_team_id and user_id=p_user_id and role='player';
end $$;

create or replace function public.sports_admin_set_match_result(p_match_id uuid,p_status text,p_home_score integer,p_away_score integer)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_match public.sports_matches%rowtype; v_comp_title text; v_home text; v_away text;
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_status not in ('scheduled','live','completed','cancelled') then raise exception 'Invalid match status' using errcode='22023'; end if;
 if p_status='completed' and (p_home_score is null or p_away_score is null or p_home_score<0 or p_away_score<0) then
  raise exception 'Completed match requires non-negative scores' using errcode='22023';
 end if;
 update public.sports_matches set status=p_status,home_score=case when p_status='completed' then p_home_score else null end,
 away_score=case when p_status='completed' then p_away_score else null end,updated_by=auth.uid(),updated_at=now()
 where id=p_match_id returning * into v_match;
 if not found then raise exception 'Match not found' using errcode='P0002'; end if;
 if p_status='completed' then
  select c.title,h.name,a.name into v_comp_title,v_home,v_away
  from public.sports_competitions c
  join public.sports_teams h on h.id=v_match.home_team_id
  join public.sports_teams a on a.id=v_match.away_team_id where c.id=v_match.competition_id;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select distinct m.user_id,'sports_match_result_'||v_match.id::text||'_'||to_char(v_match.updated_at at time zone 'UTC','YYYYMMDDHH24MISSUS'),
   'delivery','تم إعلان نتيجة المباراة',
   v_comp_title||': '||v_home||' '||v_match.home_score||' - '||v_match.away_score||' '||v_away,
   './sports-community.html',jsonb_build_object('competition_id',v_match.competition_id,'match_id',v_match.id,
   'home_score',v_match.home_score,'away_score',v_match.away_score)
  from public.sports_team_members m where m.team_id in (v_match.home_team_id,v_match.away_team_id);
 end if;
end $function$;

revoke all on function public.sports_community_list_competitions(text,text) from public,anon;
revoke all on function public.sports_admin_create_competition(text,text,text,text,text,text,timestamptz,timestamptz,integer,integer,boolean) from public,anon,authenticated;
revoke all on function public.sports_team_create(uuid,text) from public,anon;
revoke all on function public.sports_team_join_by_qr(uuid) from public,anon;
revoke all on function public.sports_team_remove_member(uuid,uuid) from public,anon;
revoke all on function public.sports_admin_set_match_result(uuid,text,integer,integer) from public,anon;
grant execute on function public.sports_community_list_competitions(text,text) to authenticated;
grant execute on function public.sports_admin_create_competition(text,text,text,text,text,text,timestamptz,timestamptz,integer,integer,boolean) to authenticated;
grant execute on function public.sports_team_create(uuid,text) to authenticated;
grant execute on function public.sports_team_join_by_qr(uuid) to authenticated;
grant execute on function public.sports_team_remove_member(uuid,uuid) to authenticated;
grant execute on function public.sports_admin_set_match_result(uuid,text,integer,integer) to authenticated;

create or replace function public.sports_community_list_team(p_team_id uuid)
returns table(team_id uuid,team_name text,captain_user_id uuid,member_user_id uuid,member_role text,joined_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.sports_team_members m where m.team_id=p_team_id and m.user_id=auth.uid())
  and not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Team membership required' using errcode='42501';
 end if;
 return query select t.id,t.name,t.captain_user_id,m.user_id,m.role,m.joined_at
 from public.sports_teams t join public.sports_team_members m on m.team_id=t.id
 where t.id=p_team_id order by (m.role='captain') desc,m.joined_at;
end $$;

create or replace function public.sports_community_list_matches(p_competition_id uuid)
returns table(id uuid,home_team text,away_team text,starts_at timestamptz,venue_name text,status text,home_score integer,away_score integer)
language plpgsql stable security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 return query select m.id,h.name,a.name,m.starts_at,m.venue_name,m.status,m.home_score,m.away_score
 from public.sports_matches m
 join public.sports_teams h on h.id=m.home_team_id
 join public.sports_teams a on a.id=m.away_team_id
 where m.competition_id=p_competition_id order by m.starts_at,m.id;
end $$;

create or replace function public.sports_admin_create_match(
 p_competition_id uuid,p_home_team_id uuid,p_away_team_id uuid,p_starts_at timestamptz,p_venue_name text default ''
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_title text; v_home text; v_away text;
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_starts_at is null or p_starts_at<=now() then raise exception 'Match start must be in the future' using errcode='22023'; end if;
 if p_home_team_id=p_away_team_id then raise exception 'Teams must be different' using errcode='22023'; end if;
 select c.title,h.name,a.name into v_title,v_home,v_away
 from public.sports_competitions c
 join public.sports_teams h on h.id=p_home_team_id and h.competition_id=c.id
 join public.sports_teams a on a.id=p_away_team_id and a.competition_id=c.id
 where c.id=p_competition_id and c.status in ('open','locked');
 if not found then raise exception 'Both teams must belong to an active competition' using errcode='23503'; end if;
 insert into public.sports_matches(competition_id,home_team_id,away_team_id,starts_at,venue_name)
 values(p_competition_id,p_home_team_id,p_away_team_id,p_starts_at,coalesce(p_venue_name,'')) returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select distinct m.user_id,'sports_match_scheduled_'||v_id::text,'delivery','تم تحديد موعد مباراة',
  v_title||': '||v_home||' × '||v_away||' · '||to_char(p_starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||' بتوقيت القاهرة.',
  './sports-community.html',jsonb_build_object('competition_id',p_competition_id,'match_id',v_id)
 from public.sports_team_members m
 where m.team_id in (p_home_team_id,p_away_team_id);
 return v_id;
end $function$;

create or replace function public.sports_admin_set_competition_status(p_competition_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_status not in ('draft','open','locked','completed','cancelled') then raise exception 'Invalid competition status' using errcode='22023'; end if;
 update public.sports_competitions set status=p_status,updated_at=now() where id=p_competition_id;
 if not found then raise exception 'Competition not found' using errcode='P0002'; end if;
end $$;

revoke all on function public.sports_community_list_team(uuid) from public,anon;
revoke all on function public.sports_community_list_matches(uuid) from public,anon;
revoke all on function public.sports_admin_create_match(uuid,uuid,uuid,timestamptz,text) from public,anon,authenticated;
revoke all on function public.sports_admin_set_competition_status(uuid,text) from public,anon,authenticated;
grant execute on function public.sports_community_list_team(uuid) to authenticated;
grant execute on function public.sports_community_list_matches(uuid) to authenticated;
grant execute on function public.sports_admin_create_match(uuid,uuid,uuid,timestamptz,text) to authenticated;
grant execute on function public.sports_admin_set_competition_status(uuid,text) to authenticated;

create or replace function public.sports_admin_list_competition_teams(p_competition_id uuid)
returns table(id uuid,name text,captain_user_id uuid,member_count bigint)
language plpgsql stable security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select t.id,t.name,t.captain_user_id,count(m.user_id)
 from public.sports_teams t left join public.sports_team_members m on m.team_id=t.id
 where t.competition_id=p_competition_id group by t.id,t.name,t.captain_user_id order by t.created_at;
end $$;
revoke all on function public.sports_admin_list_competition_teams(uuid) from public,anon,authenticated;
grant execute on function public.sports_admin_list_competition_teams(uuid) to authenticated;

create or replace function public.sports_community_standings(p_competition_id uuid)
returns table(team_id uuid,team_name text,played bigint,wins bigint,draws bigint,losses bigint,goals_for bigint,goals_against bigint,points bigint)
language plpgsql stable security definer set search_path=''
as $$
begin
 perform public.sports_community_require_enabled();
 return query
 with teams as (
  select t.id,t.name from public.sports_teams t where t.competition_id=p_competition_id
 ), results as (
  select m.home_team_id as team_id,m.home_score as gf,m.away_score as ga from public.sports_matches m
   where m.competition_id=p_competition_id and m.status='completed'
  union all
  select m.away_team_id,m.away_score,m.home_score from public.sports_matches m
   where m.competition_id=p_competition_id and m.status='completed'
 ), totals as (
  select r.team_id,count(*) played,
   count(*) filter(where r.gf>r.ga) wins,
   count(*) filter(where r.gf=r.ga) draws,
   count(*) filter(where r.gf<r.ga) losses,
   sum(r.gf) goals_for,sum(r.ga) goals_against,
   sum(case when r.gf>r.ga then 3 when r.gf=r.ga then 1 else 0 end) points
  from results r group by r.team_id
 )
 select t.id,t.name,coalesce(x.played,0),coalesce(x.wins,0),coalesce(x.draws,0),coalesce(x.losses,0),
  coalesce(x.goals_for,0),coalesce(x.goals_against,0),coalesce(x.points,0)
 from teams t left join totals x on x.team_id=t.id
 order by coalesce(x.points,0) desc,coalesce(x.goals_for,0)-coalesce(x.goals_against,0) desc,coalesce(x.goals_for,0) desc,t.name;
end $$;
revoke all on function public.sports_community_standings(uuid) from public,anon;
grant execute on function public.sports_community_standings(uuid) to authenticated;

create or replace function public.sports_admin_set_community_enabled(p_enabled boolean)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 update public.platform_feature_controls
 set enabled=p_enabled, message=case when p_enabled then 'الدوريات والبطولات الرياضية متاحة' else 'الدوريات والبطولات الرياضية متوقفة' end,
 updated_at=now()
 where feature_key='sports_community';
 if not found then
  insert into public.platform_feature_controls(feature_key,enabled,message)
  values('sports_community',p_enabled,case when p_enabled then 'الدوريات والبطولات الرياضية متاحة' else 'الدوريات والبطولات الرياضية متوقفة' end);
 end if;
end $$;
revoke all on function public.sports_admin_set_community_enabled(boolean) from public,anon,authenticated;
grant execute on function public.sports_admin_set_community_enabled(boolean) to authenticated;
