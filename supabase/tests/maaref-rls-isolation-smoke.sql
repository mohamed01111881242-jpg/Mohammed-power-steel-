-- Disposable PostgreSQL RLS acceptance harness for Maaref tenant boundaries.
-- Mirrors the repository's organization/member/request policy contract.
-- Does not replace tests against Supabase Auth in a dedicated test project.
create schema maaref_rls_test;
grant usage on schema maaref_rls_test to anon, authenticated;
create table maaref_rls_test.organizations (id uuid primary key,name text not null);
create table maaref_rls_test.memberships (
 organization_id uuid not null references maaref_rls_test.organizations(id),
 user_id uuid not null references auth.users(id),
 member_role text not null check(member_role in ('owner','admin','manager','member')),
 primary key(organization_id,user_id));
create table maaref_rls_test.service_requests (
 id uuid primary key, organization_id uuid not null references maaref_rls_test.organizations(id),
 created_by uuid not null references auth.users(id), is_public boolean not null default false,
 status text not null default 'open', summary text not null);
create function maaref_rls_test.is_org_member(p_org_id uuid) returns boolean
 language sql stable security definer set search_path=''
 as $$ select exists(select 1 from maaref_rls_test.memberships m where m.organization_id=p_org_id and m.user_id=(select auth.uid())); $$;
create function maaref_rls_test.has_org_role(p_org_id uuid,p_roles text[]) returns boolean
 language sql stable security definer set search_path=''
 as $$ select exists(select 1 from maaref_rls_test.memberships m where m.organization_id=p_org_id and m.user_id=(select auth.uid()) and m.member_role=any(p_roles)); $$;
alter table maaref_rls_test.organizations enable row level security;
alter table maaref_rls_test.memberships enable row level security;
alter table maaref_rls_test.service_requests enable row level security;
create policy org_member_select on maaref_rls_test.organizations for select to authenticated using(maaref_rls_test.is_org_member(id));
create policy membership_select_self_or_org_admin on maaref_rls_test.memberships for select to authenticated using(user_id=(select auth.uid()) or maaref_rls_test.has_org_role(organization_id,array['owner','admin']));
create policy request_select_public_or_member on maaref_rls_test.service_requests for select using((is_public=true and status='open') or maaref_rls_test.is_org_member(organization_id));
create policy request_insert_member_self on maaref_rls_test.service_requests for insert to authenticated with check(created_by=(select auth.uid()) and maaref_rls_test.is_org_member(organization_id));
create policy request_update_org_admin on maaref_rls_test.service_requests for update to authenticated using(maaref_rls_test.has_org_role(organization_id,array['owner','admin','manager'])) with check(maaref_rls_test.has_org_role(organization_id,array['owner','admin','manager']));
grant select on maaref_rls_test.organizations,maaref_rls_test.memberships,maaref_rls_test.service_requests to anon,authenticated;
grant insert,update on maaref_rls_test.service_requests to authenticated;
insert into auth.users(id) values ('10000000-0000-4000-8000-000000000001'),('20000000-0000-4000-8000-000000000002') on conflict(id) do nothing;
insert into maaref_rls_test.organizations(id,name) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Tenant A'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Tenant B');
insert into maaref_rls_test.memberships(organization_id,user_id,member_role) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001','owner'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','20000000-0000-4000-8000-000000000002','owner');
insert into maaref_rls_test.service_requests(id,organization_id,created_by,is_public,status,summary) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',false,'open','private A'),
 ('22222222-2222-4222-8222-222222222222','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','20000000-0000-4000-8000-000000000002',false,'open','private B'),
 ('33333333-3333-4333-8333-333333333333','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'open','public open'),
 ('44444444-4444-4444-8444-444444444444','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'closed','public closed');
begin;
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$ begin
 if (select count(*) from maaref_rls_test.service_requests)<>1 then raise exception 'anon must see only public open request'; end if;
 if exists(select 1 from maaref_rls_test.organizations) then raise exception 'anon must not see organizations'; end if;
end $$;
reset role; commit;
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
do $$ declare v_rows integer; begin
 if not exists(select 1 from maaref_rls_test.service_requests where id='11111111-1111-4111-8111-111111111111') then raise exception 'A must see own request'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='22222222-2222-4222-8222-222222222222') then raise exception 'A must not see B request'; end if;
 if exists(select 1 from maaref_rls_test.organizations where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb') then raise exception 'A must not see B organization'; end if;
 update maaref_rls_test.service_requests set summary='unauthorized' where id='22222222-2222-4222-8222-222222222222';
 get diagnostics v_rows=row_count; if v_rows<>0 then raise exception 'A must not update B request'; end if;
 begin
  insert into maaref_rls_test.service_requests(id,organization_id,created_by,summary)
  values('55555555-5555-4555-8555-555555555555','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','20000000-0000-4000-8000-000000000002','forged');
  raise exception 'A must not forge created_by';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role; commit;
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000002',true);
do $$ begin
 if not exists(select 1 from maaref_rls_test.service_requests where id='22222222-2222-4222-8222-222222222222') then raise exception 'B must see own request'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='11111111-1111-4111-8111-111111111111') then raise exception 'B must not see A request'; end if;
 if exists(select 1 from maaref_rls_test.organizations where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then raise exception 'B must not see A organization'; end if;
end $$;
reset role; commit;
drop schema maaref_rls_test cascade;
select 'Maaref tenant RLS isolation smoke test passed' as result;
