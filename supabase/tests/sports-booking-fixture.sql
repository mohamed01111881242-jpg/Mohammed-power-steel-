-- Disposable PostgreSQL fixture for the sports-first booking proposal.
-- This is deliberately isolated test scaffolding, not a production schema migration.
create schema if not exists auth;
create schema if not exists private;
create schema if not exists extensions;

do $$ begin
  create role anon nologin;
exception when duplicate_object then null; end $$;
do $$ begin
  create role authenticated nologin;
exception when duplicate_object then null; end $$;
do $$ begin
  create role service_role nologin bypassrls;
exception when duplicate_object then null; end $$;

grant usage on schema public,auth,private,extensions to anon,authenticated,service_role;

create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;

create or replace function auth.jwt()
returns jsonb language sql stable
as $$ select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb $$;

create table auth.users(id uuid primary key);
create table public.organizations(
  id uuid primary key,
  account_type text not null,
  specialties text[] not null default '{}',
  is_listed boolean not null default false,
  is_verified boolean not null default false
);
create table public.memberships(
  user_id uuid not null references auth.users(id),
  organization_id uuid not null references public.organizations(id),
  member_role text not null,
  primary key(user_id,organization_id,member_role)
);

-- Match the application's authenticated ability to resolve organization metadata in RLS predicates.
grant select on public.organizations to anon,authenticated,service_role;

create or replace function private.has_org_role(p_org_id uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $$
  select exists(
    select 1 from public.memberships m
    where m.organization_id=p_org_id
      and m.user_id=(select auth.uid())
      and m.member_role=any(p_roles)
  )
$$;
revoke all on function private.has_org_role(uuid,text[]) from public;
grant execute on function private.has_org_role(uuid,text[]) to anon,authenticated,service_role;

insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003'),
 ('10000000-0000-4000-8000-000000000004'),
 ('10000000-0000-4000-8000-000000000005')
on conflict do nothing;

insert into public.organizations(id,account_type,specialties,is_listed,is_verified)
values('20000000-0000-4000-8000-000000000001','company',array['sports_venue'],true,true)
on conflict do nothing;

insert into public.organizations(id,account_type,specialties,is_listed,is_verified)
values('20000000-0000-4000-8000-000000000002','company',array['sports_venue'],true,true)
on conflict do nothing;

insert into public.memberships(user_id,organization_id,member_role) values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','owner'),
 ('10000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000002','owner')
on conflict do nothing;
