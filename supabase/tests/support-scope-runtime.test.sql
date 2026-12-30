-- Isolated PostgreSQL integration test for the support roster and case-context migration.
-- This file runs only against the disposable GitHub Actions PostgreSQL service.
\set ON_ERROR_STOP on
begin;

do $$
begin
  if not exists (select 1 from pg_roles where rolname='authenticated') then
    create role authenticated;
  end if;
  if not exists (select 1 from pg_roles where rolname='anon') then
    create role anon;
  end if;
end;
$$;

create schema if not exists auth;
create schema if not exists private;

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid;
$$;

create table auth.users (
  id uuid primary key,
  email text not null
);
create table public.platform_admins (user_id uuid primary key);
create table public.platform_admin_staff (
  user_id uuid primary key,
  is_active boolean not null,
  permissions text[] not null default '{}',
  support_departments text[] not null default '{}'
);
create table public.profiles (
  id uuid primary key,
  full_name text
);
create table public.support_cases (
  id uuid primary key,
  requester_user_id uuid not null,
  assigned_to uuid,
  department text not null,
  related_entity_type text,
  related_entity_id uuid
);
create table public.service_requests (
  id uuid primary key,
  title text,
  status text
);
create table public.bus_bookings (
  id uuid primary key,
  pickup_label text,
  dropoff_label text,
  status text
);

create or replace function private.is_platform_admin()
returns boolean
language sql
stable
security definer
set search_path=''
as $$
  select exists (
    select 1 from public.platform_admins a where a.user_id=(select auth.uid())
  );
$$;

create or replace function private.is_support_agent_for_department(p_user_id uuid,p_department text)
returns boolean
language sql
stable
security definer
set search_path=''
as $$
  select p_user_id is not null and p_department is not null and exists (
    select 1 from public.platform_admin_staff s
    where s.user_id=p_user_id and s.is_active
      and 'support.read'=any(s.permissions)
      and (
        s.support_departments @> array['all']::text[]
        or s.support_departments @> array[p_department]::text[]
        or s.support_departments @> array['general']::text[]
      )
  );
$$;

create or replace function public.admin_check_platform_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path=''
as $$
  select private.is_platform_admin() or exists (
    select 1 from public.platform_admin_staff s
    where s.user_id=(select auth.uid()) and s.is_active
      and p_permission=any(s.permissions)
  );
$$;

\ir ../migrations/20261230235930_scope_support_roster_and_case_context.sql

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','owner@example.test'),
 ('00000000-0000-0000-0000-000000000002','transport-agent@example.test'),
 ('00000000-0000-0000-0000-000000000003','transport-peer@example.test'),
 ('00000000-0000-0000-0000-000000000004','restaurant-agent@example.test'),
 ('00000000-0000-0000-0000-000000000005','inactive-agent@example.test'),
 ('00000000-0000-0000-0000-000000000006','support-supervisor@example.test'),
 ('00000000-0000-0000-0000-000000000007','requester@example.test');

insert into public.platform_admins values ('00000000-0000-0000-0000-000000000001');
insert into public.platform_admin_staff(user_id,is_active,permissions,support_departments) values
 ('00000000-0000-0000-0000-000000000002',true,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000003',true,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000004',true,array['support.read'],array['restaurants']),
 ('00000000-0000-0000-0000-000000000005',false,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000006',true,array['support.manage'],array['all']),
 ('00000000-0000-0000-0000-000000000001',true,array['support.read','support.manage'],array['all']);

insert into public.profiles(id,full_name) values
 ('00000000-0000-0000-0000-000000000001','Owner'),
 ('00000000-0000-0000-0000-000000000002','Transport Agent'),
 ('00000000-0000-0000-0000-000000000003','Transport Peer'),
 ('00000000-0000-0000-0000-000000000004','Restaurant Agent'),
 ('00000000-0000-0000-0000-000000000005','Inactive Agent'),
 ('00000000-0000-0000-0000-000000000006','Supervisor'),
 ('00000000-0000-0000-0000-000000000007','Requester');

insert into public.service_requests(id,title,status) values
 ('10000000-0000-0000-0000-000000000001','Transport request','open'),
 ('10000000-0000-0000-0000-000000000002','Restaurant request','open'),
 ('10000000-0000-0000-0000-000000000003','Inactive agent request','open');

insert into public.support_cases(id,requester_user_id,assigned_to,department,related_entity_type,related_entity_id) values
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','transport','service_request','10000000-0000-0000-0000-000000000001'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','restaurants','service_request','10000000-0000-0000-0000-000000000002'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000005','transport','service_request','10000000-0000-0000-0000-000000000003');

grant usage on schema public to authenticated;
grant execute on function public.support_list_agents() to authenticated;
grant execute on function public.support_get_case_context(uuid) to authenticated;

set local role authenticated;

-- A transport agent sees only active agents with an overlapping support scope.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
declare v_count integer; v_missing_message text; v_denied_message text;
begin
  select count(*) into v_count from public.support_list_agents();
  if v_count<>2 then raise exception 'Expected exactly two transport agents in scoped roster; got %',v_count; end if;
  if exists(select 1 from public.support_list_agents() where email='restaurant-agent@example.test') then
    raise exception 'Cross-department agent leaked into roster';
  end if;
  if exists(select 1 from public.support_list_agents() where email='inactive-agent@example.test') then
    raise exception 'Inactive agent leaked into roster';
  end if;
  if exists(select 1 from public.support_list_agents() where email='owner@example.test') then
    raise exception 'Platform owner must not be exposed to ordinary agent roster';
  end if;
  if not exists(select 1 from public.support_get_case_context('20000000-0000-0000-0000-000000000001')) then
    raise exception 'Assigned transport agent should read own case context';
  end if;
  begin
    perform * from public.support_get_case_context('20000000-0000-0000-0000-000000000002');
    raise exception 'Wrong-department assignment unexpectedly retained context access';
  exception when insufficient_privilege then
    get stacked diagnostics v_denied_message = message_text;
  end;
  begin
    perform * from public.support_get_case_context('20000000-0000-0000-0000-000000000099');
    raise exception 'Nonexistent case unexpectedly returned context';
  exception when insufficient_privilege then
    get stacked diagnostics v_missing_message = message_text;
  end;
  if v_denied_message is distinct from v_missing_message then
    raise exception 'Case existence is distinguishable: denied=%, missing=%',v_denied_message,v_missing_message;
  end if;
end;
$$;

-- An inactive former assignee must lose access immediately.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',true);
do $$
begin
  begin
    perform * from public.support_get_case_context('20000000-0000-0000-0000-000000000003');
    raise exception 'Inactive former agent unexpectedly retained context access';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- Requesters retain access to their own related context.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000007',true);
do $$
begin
  if not exists(select 1 from public.support_get_case_context('20000000-0000-0000-0000-000000000001')) then
    raise exception 'Requester lost access to own related case context';
  end if;
end;
$$;

-- Supervisors retain the full roster, including the platform owner entry.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
do $$
begin
  if not exists(select 1 from public.support_list_agents() where email='restaurant-agent@example.test') then
    raise exception 'Supervisor must see all active support departments';
  end if;
  if not exists(select 1 from public.support_list_agents() where email='owner@example.test' and is_supervisor) then
    raise exception 'Supervisor must see platform owner entry';
  end if;
  if (select count(*) from public.support_list_agents() where email='owner@example.test')<>1 then
    raise exception 'Platform owner duplicated in support roster when also registered as staff';
  end if;
  if not exists(select 1 from public.support_get_case_context('20000000-0000-0000-0000-000000000002')) then
    raise exception 'Supervisor should read case context across departments';
  end if;
end;
$$;

-- Platform owner retains full roster visibility.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $$
begin
  if not exists(select 1 from public.support_list_agents() where email='restaurant-agent@example.test') then
    raise exception 'Platform owner must see all active support departments';
  end if;
end;
$$;

reset role;
rollback;
