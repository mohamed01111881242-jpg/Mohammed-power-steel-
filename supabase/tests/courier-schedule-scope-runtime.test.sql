-- Isolated runtime checks for courier schedule visibility.
-- Runs only in the disposable PostgreSQL 16 GitHub Actions service.
\set ON_ERROR_STOP on
begin;

do $$
begin
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
end;
$$;

create schema if not exists auth;
create schema if not exists private;

create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid; $$;

create table public.platform_admins(user_id uuid primary key);
create table public.test_org_memberships(
  user_id uuid not null, organization_id uuid not null, role text not null,
  primary key(user_id,organization_id)
);
create table public.platform_admin_staff(
  user_id uuid primary key, is_active boolean not null, permissions text[] not null
);
create table public.courier_operating_hours(
  organization_id uuid, courier_user_id uuid, timezone text, weekday integer,
  is_off boolean, opens_at time, closes_at time
);
create table public.courier_shift_requests(
  organization_id uuid, requester_user_id uuid, counterpart_user_id uuid,
  request_type text, status text, starts_at timestamptz, ends_at timestamptz,
  courier_source text
);
create table public.platform_courier_profiles(user_id uuid, approval_status text);
create table public.platform_courier_operating_hours(
  user_id uuid, weekday smallint, is_off boolean, opens_at time, closes_at time
);
create table public.platform_courier_leave_requests(
  courier_user_id uuid, status text, starts_at timestamptz, ends_at timestamptz
);

create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.platform_admins a where a.user_id=(select auth.uid())); $$;

create or replace function private.has_org_role(p_organization_id uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $$
  select exists(
    select 1 from public.test_org_memberships m
    where m.organization_id=p_organization_id and m.user_id=(select auth.uid())
      and m.role=any(p_roles)
  );
$$;

\ir ../migrations/20261230235900_restrict_courier_schedule_visibility_to_owner.sql

-- Mirror the production ACL observed during the read-only audit:
-- authenticated callers only; no PUBLIC/anon execute grant.
revoke all on function public.is_courier_scheduled_now(uuid,uuid) from public,anon;
revoke all on function public.is_platform_courier_scheduled_now(uuid) from public,anon;
grant execute on function public.is_courier_scheduled_now(uuid,uuid) to authenticated;
grant execute on function public.is_platform_courier_scheduled_now(uuid) to authenticated;

insert into public.platform_admins values ('00000000-0000-0000-0000-000000000001');
insert into public.platform_admin_staff values
 ('00000000-0000-0000-0000-000000000004',true,array['delivery.manage']);
insert into public.test_org_memberships values
 ('00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','manager');

insert into public.courier_shift_requests(
 organization_id,requester_user_id,request_type,status,starts_at,ends_at,courier_source
) values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003',
  'extra_shift','approved',now()-interval '1 hour',now()+interval '1 hour','organization'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005',
  'extra_shift','approved',now()-interval '1 hour',now()+interval '1 hour','organization'),
 (null,'00000000-0000-0000-0000-000000000006',
  'extra_shift','approved',now()-interval '1 hour',now()+interval '1 hour','platform');

insert into public.platform_courier_profiles values ('00000000-0000-0000-0000-000000000006','approved');

-- Courier self and same-organization manager can read; cross-org legacy staff cannot.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
do $$ begin
  if not public.is_courier_scheduled_now('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003') then
    raise exception 'Courier must retain self schedule visibility';
  end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$ begin
  if not public.is_courier_scheduled_now('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003') then
    raise exception 'Organization manager must retain same-organization schedule visibility';
  end if;
  begin
    perform public.is_courier_scheduled_now('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005');
    raise exception 'Organization manager unexpectedly read another organization schedule';
  exception when insufficient_privilege then null;
  end;
end $$;

-- A legacy delivery.manage staff member must not gain platform-wide schedule visibility.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
do $$ begin
  begin
    perform public.is_courier_scheduled_now('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003');
    raise exception 'Legacy delivery.manage unexpectedly bypassed organization scope';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000006');
    raise exception 'Legacy delivery.manage unexpectedly read platform courier schedule';
  exception when insufficient_privilege then null;
  end;
end $$;

-- Platform owner retains explicit global visibility.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $$ begin
  if not public.is_courier_scheduled_now('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005') then
    raise exception 'Platform owner lost global organization courier schedule visibility';
  end if;
  if not public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000006') then
    raise exception 'Platform owner lost platform courier schedule visibility';
  end if;
end $$;

-- Platform courier retains self schedule visibility.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
do $$ begin
  if not public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000006') then
    raise exception 'Platform courier must retain self schedule visibility';
  end if;
end $$;

reset role;

do $$ begin
  if has_function_privilege('anon','public.is_courier_scheduled_now(uuid,uuid)','EXECUTE') then
    raise exception 'Anonymous callers must not execute organization courier schedule RPC';
  end if;
  if has_function_privilege('anon','public.is_platform_courier_scheduled_now(uuid)','EXECUTE') then
    raise exception 'Anonymous callers must not execute platform courier schedule RPC';
  end if;
end $$;

rollback;
