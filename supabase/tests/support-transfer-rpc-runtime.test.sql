-- Full disposable PostgreSQL behavior test for support_transfer_case().
-- Executes the actual candidate migration; never run against production.
\set ON_ERROR_STOP on
begin;

do $$ begin
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon; end if;
end $$;

create schema if not exists auth;
create schema if not exists private;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table auth.users(id uuid primary key,email text not null);
create table public.platform_admins(user_id uuid primary key);
create table public.platform_admin_staff(
 user_id uuid primary key,is_active boolean not null,permissions text[] not null default '{}',
 support_departments text[] not null default '{}'
);
create table public.profiles(id uuid primary key,full_name text);
create table public.support_cases(
 id uuid primary key,requester_user_id uuid not null,assigned_to uuid,department text not null,
 sector text,category text,subject text,status text not null default 'assigned',
 priority text not null default 'normal',created_at timestamptz default now(),
 updated_at timestamptz default now(),assigned_at timestamptz,
 escalation_notified_at timestamptz,sla_due_at timestamptz,
 first_response_at timestamptz,last_agent_activity_at timestamptz,
 resolved_at timestamptz,closed_at timestamptz,sla_remaining_seconds integer,sla_paused_at timestamptz
);
create table public.support_case_messages(
 id uuid primary key default gen_random_uuid(),case_id uuid not null,sender_user_id uuid not null,
 sender_role text not null,body text not null,is_internal boolean not null default false,
 created_at timestamptz not null default now()
);
create table public.support_case_assignment_history(
 id uuid primary key default gen_random_uuid(),case_id uuid not null,from_user_id uuid,
 to_user_id uuid,actor_user_id uuid,action text not null,reason text not null,
 created_at timestamptz not null default now()
);
create table public.service_requests(id uuid primary key,title text,status text);
create table public.bus_bookings(id uuid primary key,pickup_label text,dropoff_label text,status text);

create or replace function private.is_platform_admin() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.platform_admins a where a.user_id=(select auth.uid()))
$$;
create or replace function public.admin_check_platform_permission(p_permission text) returns boolean
language sql stable security definer set search_path='' as $$
 select private.is_platform_admin() or exists(
  select 1 from public.platform_admin_staff s where s.user_id=(select auth.uid())
   and s.is_active and p_permission=any(s.permissions)
 )
$$;
create or replace function private.queue_maaref_notification(
 p_user_id uuid,p_dedupe_key text,p_kind text,p_title text,p_body text,p_target text,p_payload jsonb
) returns void language plpgsql security definer set search_path='' as $$
begin
  return;
end $$;

\ir ../migrations/20261230160000_enforce_support_department_scope.sql

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','owner@test.invalid'),
 ('00000000-0000-0000-0000-000000000002','transport-a@test.invalid'),
 ('00000000-0000-0000-0000-000000000003','transport-b@test.invalid'),
 ('00000000-0000-0000-0000-000000000004','restaurant@test.invalid'),
 ('00000000-0000-0000-0000-000000000005','inactive@test.invalid'),
 ('00000000-0000-0000-0000-000000000006','supervisor@test.invalid'),
 ('00000000-0000-0000-0000-000000000007','requester@test.invalid');
insert into public.platform_admins values('00000000-0000-0000-0000-000000000001');
insert into public.platform_admin_staff(user_id,is_active,permissions,support_departments) values
 ('00000000-0000-0000-0000-000000000002',true,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000003',true,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000004',true,array['support.read'],array['restaurants']),
 ('00000000-0000-0000-0000-000000000005',false,array['support.read'],array['transport']),
 ('00000000-0000-0000-0000-000000000006',true,array['support.manage'],array['all']);
insert into public.support_cases(id,requester_user_id,assigned_to,department) values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','transport'),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','transport'),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','transport'),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','transport');

grant usage on schema public,private,auth to authenticated;
-- Disposable harness only: allow assertions to inspect state after RPC calls.
grant select on public.support_cases, public.support_case_assignment_history to authenticated;
-- The migration grants only the intended support RPCs; private helper grants remain revoked.
set local role authenticated;

-- Matching agent transfers to active peer in the same department.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$ begin
 if not public.support_transfer_case('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003','handoff within transport') then
  raise exception 'same-department transfer did not succeed';
 end if;
 if (select assigned_to from public.support_cases where id='10000000-0000-0000-0000-000000000001')
   <> '00000000-0000-0000-0000-000000000003' then raise exception 'assignment was not updated'; end if;
 if not exists(select 1 from public.support_case_assignment_history
   where case_id='10000000-0000-0000-0000-000000000001' and actor_user_id='00000000-0000-0000-0000-000000000002'
   and action='transferred' and reason='handoff within transport') then
  raise exception 'transfer audit history missing';
 end if;
end $$;

-- Cross-department and inactive target are rejected for a regular agent.
do $$ declare denied boolean; begin
 denied:=false;
 begin perform public.support_transfer_case('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000004','wrong department');
 exception when raise_exception then
   if sqlerrm like 'Target user is not an active support agent%' then denied:=true; else raise; end if;
 end;
 if not denied then raise exception 'cross-department target unexpectedly accepted'; end if;
 denied:=false;
 begin perform public.support_transfer_case('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005','inactive target');
 exception when raise_exception then
   if sqlerrm like 'Target user is not an active support agent%' then denied:=true; else raise; end if;
 end;
 if not denied then raise exception 'inactive target unexpectedly accepted'; end if;
end $$;

-- A stale assignee loses transfer rights immediately after department revocation.
reset role;
update public.platform_admin_staff set support_departments=array['restaurants']
where user_id='00000000-0000-0000-0000-000000000002';
set local role authenticated;
do $$ declare denied boolean; begin
 denied:=false;
 begin perform public.support_transfer_case('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','stale assignment');
 exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'revoked agent retained transfer rights'; end if;
end $$;

-- Supervisor can transfer across departments, but still requires an active target.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
do $$ begin
 if not public.support_transfer_case('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','supervisor reassignment') then
  raise exception 'supervisor cross-department transfer failed';
 end if;
 if (select department from public.support_cases where id='10000000-0000-0000-0000-000000000004') <> 'restaurants' then
  raise exception 'supervisor handoff did not move the case into the target department';
 end if;
end $$;

reset role;
rollback;
