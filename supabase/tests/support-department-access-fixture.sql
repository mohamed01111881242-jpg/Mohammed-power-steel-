\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create schema auth;
create schema private;
grant usage on schema private to authenticated;

create table auth.users(id uuid primary key, email text);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create table public.profiles(id uuid primary key, full_name text);
create table public.platform_admin_staff(
  user_id uuid primary key, permissions text[] not null default '{}',
  is_active boolean not null default true, support_departments text[] not null default '{}',
  updated_at timestamptz default now()
);
create table public.platform_admins(user_id uuid primary key);
create table public.support_cases(
  id uuid primary key, requester_user_id uuid not null, sector text, category text,
  subject text, related_entity_type text, related_entity_id uuid, department text,
  status text, priority text, assigned_to uuid, assigned_at timestamptz,
  resolved_at timestamptz, closed_at timestamptz, created_at timestamptz default now(),
  updated_at timestamptz default now(), first_response_at timestamptz,
  last_agent_activity_at timestamptz, sla_due_at timestamptz, escalation_notified_at timestamptz
);
create table public.support_case_messages(
  id uuid primary key default gen_random_uuid(), case_id uuid not null,
  sender_user_id uuid not null, sender_role text, body text, is_internal boolean default false,
  created_at timestamptz default now()
);
create table public.support_case_assignment_history(
  id uuid primary key default gen_random_uuid(), case_id uuid not null,
  from_user_id uuid, to_user_id uuid, actor_user_id uuid, action text,
  reason text, created_at timestamptz default now()
);
create table public.service_requests(id uuid primary key, title text, status text);
create table public.bus_bookings(
  id uuid primary key, pickup_label text, dropoff_label text, status text
);
create table public.platform_admin_audit_log(
  actor_user_id uuid, action text, entity_type text, entity_id uuid, details jsonb
);

create or replace function public.admin_check_platform_permission(p_permission text)
returns boolean language sql stable as $$
  select exists(
    select 1 from public.platform_admin_staff s
    where s.user_id=auth.uid() and s.is_active and p_permission=any(s.permissions)
  ) or (p_permission='support.manage' and exists(select 1 from public.platform_admins a where a.user_id=auth.uid()));
$$;
create or replace function public.support_claim_case(p_case_id uuid) returns boolean
language plpgsql security definer set search_path=''
as $claim$
declare v_rows integer;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Only a support supervisor can claim an unassigned ticket' using errcode='42501';
  end if;
  update public.support_cases
  set assigned_to=auth.uid(),assigned_at=now(),
      status=case when status='open' then 'assigned' else status end,
      updated_at=now()
  where id=p_case_id and assigned_to is null and status not in ('resolved','closed');
  get diagnostics v_rows=row_count;
  if v_rows=1 then
    insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action)
    values(p_case_id,null,auth.uid(),auth.uid(),'claimed');
    return true;
  end if;
  return false;
end
$claim$;
revoke all on function public.support_claim_case(uuid) from public,anon;
grant execute on function public.support_claim_case(uuid) to authenticated;

create or replace function private.test_message_count(p_case_id uuid)
returns integer language sql stable security definer set search_path=public,pg_temp as $test$
  select count(*)::integer from public.support_case_messages where case_id=p_case_id
$test$;
revoke all on function private.test_message_count(uuid) from public;
grant execute on function private.test_message_count(uuid) to authenticated;

create or replace function private.test_case_status(p_case_id uuid)
returns text language sql stable security definer set search_path=public,pg_temp as $test$
  select status from public.support_cases where id=p_case_id
$test$;
revoke all on function private.test_case_status(uuid) from public;
grant execute on function private.test_case_status(uuid) to authenticated;

create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path=public,pg_temp as $owner$
  select exists(select 1 from public.platform_admins where user_id=auth.uid())
$owner$;

create or replace function public.admin_set_platform_staff(
  p_user_id uuid, p_permissions text[], p_is_active boolean default true
) returns jsonb
language plpgsql security definer set search_path='' as $staff$
declare v_rows integer;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  update public.platform_admin_staff
  set permissions=coalesce(p_permissions,array[]::text[]),is_active=p_is_active,updated_at=now()
  where user_id=p_user_id and not exists(select 1 from public.platform_admins where user_id=p_user_id);
  get diagnostics v_rows=row_count;
  if v_rows=0 then raise exception 'Synthetic staff account not found'; end if;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_staff_upsert','platform_staff',p_user_id,
    jsonb_build_object('permissions',p_permissions,'is_active',p_is_active));
  return jsonb_build_object('user_id',p_user_id,'permissions',coalesce(p_permissions,array[]::text[]),'is_active',p_is_active);
end
$staff$;
revoke all on function public.admin_set_platform_staff(uuid,text[],boolean) from public,anon;
grant execute on function public.admin_set_platform_staff(uuid,text[],boolean) to authenticated;

create or replace function private.test_staff_state(p_user_id uuid)
returns jsonb language sql stable security definer set search_path=public,pg_temp as $test$
  select jsonb_build_object('permissions',permissions,'is_active',is_active,'departments',support_departments)
  from public.platform_admin_staff where user_id=p_user_id
$test$;
revoke all on function private.test_staff_state(uuid) from public;
grant execute on function private.test_staff_state(uuid) to authenticated;



create or replace function private.queue_maaref_notification(
  uuid,text,text,text,text,text,jsonb
) returns void language plpgsql as $body$ begin return; end; $body$;

insert into auth.users(id,email) values
('10000000-0000-4000-8000-000000000001','requester@test.invalid'),
('10000000-0000-4000-8000-000000000002','agent@test.invalid'),
('10000000-0000-4000-8000-000000000003','manager@test.invalid'),
('10000000-0000-4000-8000-000000000004','other-agent@test.invalid'),
('10000000-0000-4000-8000-000000000005','mohamed01111881242@gmail.com');
insert into public.profiles(id,full_name) values
('10000000-0000-4000-8000-000000000001','Requester'),
('10000000-0000-4000-8000-000000000002','Agent'),
('10000000-0000-4000-8000-000000000003','Manager'),
('10000000-0000-4000-8000-000000000004','Other Agent'),
('10000000-0000-4000-8000-000000000005','Platform Owner');
insert into public.platform_admin_staff(user_id,permissions,support_departments) values
('10000000-0000-4000-8000-000000000002',array['support.read'],array['transport']),
('10000000-0000-4000-8000-000000000003',array['support.manage'],array['all']),
('10000000-0000-4000-8000-000000000004',array['support.read'],array['transport']);
insert into public.platform_admins(user_id) values
('10000000-0000-4000-8000-000000000005');
insert into public.service_requests(id,title,status) values
('20000000-0000-4000-8000-000000000001','Test service request','open');
insert into public.support_cases(
 id,requester_user_id,sector,category,subject,related_entity_type,related_entity_id,
 department,status,priority,assigned_to
) values (
 '30000000-0000-4000-8000-000000000001',
 '10000000-0000-4000-8000-000000000001','services','general','Fixture support case',
 'service_request','20000000-0000-4000-8000-000000000001',
 'transport','assigned','normal','10000000-0000-4000-8000-000000000002'
);
insert into public.support_case_messages(case_id,sender_user_id,sender_role,body,is_internal)
values
('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','requester','Public request message',false),
('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','agent','Internal note',true);
insert into public.support_case_assignment_history(case_id,to_user_id,actor_user_id,action,reason)
values ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','assigned','Fixture assignment');
