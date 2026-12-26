-- Disposable PostgreSQL harness mirroring the final Maaref request visibility rules.
-- Verifies that customer members cannot read the provider marketplace feed,
-- while eligible provider organizations see only matching, targeted requests.
-- This is not a substitute for replaying all production migrations with Supabase Auth.

create schema maaref_rls_test;
grant usage on schema maaref_rls_test to anon, authenticated;
create table maaref_rls_test.organizations (
 id uuid primary key, name text not null, account_type text not null
);
create table maaref_rls_test.memberships (
 organization_id uuid not null references maaref_rls_test.organizations(id),
 user_id uuid not null references auth.users(id),
 member_role text not null check(member_role in ('owner','admin','manager','member')),
 primary key(organization_id,user_id)
);
create table maaref_rls_test.service_requests (
 id uuid primary key, organization_id uuid not null references maaref_rls_test.organizations(id),
 created_by uuid not null references auth.users(id), is_public boolean not null default false,
 status text not null default 'open', request_type text not null default 'service',
 targeted_provider_organization_id uuid, summary text not null
);

create function maaref_rls_test.is_org_member(p_org_id uuid) returns boolean
 language sql stable security definer set search_path=''
 as $$ select exists(select 1 from maaref_rls_test.memberships m where m.organization_id=p_org_id and m.user_id=(select auth.uid())); $$;
create function maaref_rls_test.has_org_role(p_org_id uuid,p_roles text[]) returns boolean
 language sql stable security definer set search_path=''
 as $$ select exists(select 1 from maaref_rls_test.memberships m where m.organization_id=p_org_id and m.user_id=(select auth.uid()) and m.member_role=any(p_roles)); $$;
create function maaref_rls_test.can_view_provider_marketplace_request(p_request_type text,p_targeted_provider_organization_id uuid)
 returns boolean language sql stable security definer set search_path=''
 as $$
 select (select auth.uid()) is not null and exists(
  select 1 from maaref_rls_test.memberships m
  join maaref_rls_test.organizations o on o.id=m.organization_id
  where m.user_id=(select auth.uid())
   and o.account_type=any(array['company','contractor','workshop','factory','professional','supplier','restaurant','delivery_company'])
   and (p_targeted_provider_organization_id is null or p_targeted_provider_organization_id=o.id)
   and ((o.account_type='restaurant' and p_request_type='food_order')
     or (o.account_type='delivery_company' and p_request_type='delivery')
     or (o.account_type not in ('restaurant','delivery_company') and p_request_type not in ('food_order','delivery')))
 );
 $$;
revoke all on function maaref_rls_test.is_org_member(uuid) from public;
revoke all on function maaref_rls_test.has_org_role(uuid,text[]) from public;
revoke all on function maaref_rls_test.can_view_provider_marketplace_request(text,uuid) from public;
grant execute on function maaref_rls_test.is_org_member(uuid) to authenticated;
grant execute on function maaref_rls_test.has_org_role(uuid,text[]) to authenticated;
grant execute on function maaref_rls_test.can_view_provider_marketplace_request(text,uuid) to authenticated;

alter table maaref_rls_test.organizations enable row level security;
alter table maaref_rls_test.memberships enable row level security;
alter table maaref_rls_test.service_requests enable row level security;
create policy org_member_select on maaref_rls_test.organizations
 for select to authenticated using(maaref_rls_test.is_org_member(id));
create policy membership_select_self_or_org_admin on maaref_rls_test.memberships
 for select to authenticated using(user_id=(select auth.uid()) or maaref_rls_test.has_org_role(organization_id,array['owner','admin']));
create policy request_select_members on maaref_rls_test.service_requests
 for select to authenticated using(maaref_rls_test.is_org_member(organization_id));
create policy request_select_provider_marketplace on maaref_rls_test.service_requests
 for select to authenticated using(is_public=true and status='open'
  and maaref_rls_test.can_view_provider_marketplace_request(request_type,targeted_provider_organization_id));
create policy request_insert_member_self on maaref_rls_test.service_requests
 for insert to authenticated with check(created_by=(select auth.uid()) and maaref_rls_test.is_org_member(organization_id));
create policy request_update_org_admin on maaref_rls_test.service_requests
 for update to authenticated using(maaref_rls_test.has_org_role(organization_id,array['owner','admin','manager']))
 with check(maaref_rls_test.has_org_role(organization_id,array['owner','admin','manager']));
grant select on maaref_rls_test.organizations,maaref_rls_test.memberships,maaref_rls_test.service_requests to anon,authenticated;
grant insert,update on maaref_rls_test.service_requests to authenticated;

insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('20000000-0000-4000-8000-000000000002'),
 ('30000000-0000-4000-8000-000000000003'),
 ('40000000-0000-4000-8000-000000000004')
on conflict(id) do nothing;
insert into maaref_rls_test.organizations(id,name,account_type) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Customer A','customer'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Provider B','company'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','Provider C','company');
insert into maaref_rls_test.memberships(organization_id,user_id,member_role) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001','owner'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','20000000-0000-4000-8000-000000000002','owner'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','30000000-0000-4000-8000-000000000003','owner');
insert into maaref_rls_test.service_requests(id,organization_id,created_by,is_public,status,request_type,targeted_provider_organization_id,summary) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',false,'open','service',null,'private customer A'),
 ('22222222-2222-4222-8222-222222222222','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','20000000-0000-4000-8000-000000000002',false,'open','service',null,'private provider B'),
 ('33333333-3333-4333-8333-333333333333','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'open','service',null,'public untargeted service'),
 ('44444444-4444-4444-8444-444444444444','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'open','service','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','targeted provider B'),
 ('55555555-5555-4555-8555-555555555555','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'open','service','cccccccc-cccc-4ccc-8ccc-cccccccccccc','targeted provider C'),
 ('66666666-6666-4666-8666-666666666666','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'open','food_order',null,'restaurant-only order'),
 ('77777777-7777-4777-8777-777777777777','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001',true,'closed','service',null,'closed public request');

-- Anonymous users cannot read marketplace requests.
begin;
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$ begin
 if exists(select 1 from maaref_rls_test.service_requests) then raise exception 'anon must not read service requests'; end if;
 if exists(select 1 from maaref_rls_test.organizations) then raise exception 'anon must not read organizations'; end if;
end $$;
reset role; commit;

-- Customer A sees its own tenant request only, never the public provider feed.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
do $$ declare v_rows integer; begin
 if (select count(*) from maaref_rls_test.service_requests where organization_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>6 then raise exception 'customer A must see its own organization requests'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='22222222-2222-4222-8222-222222222222') then raise exception 'customer A must not see provider B private request'; end if;
 if exists(select 1 from maaref_rls_test.organizations where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb') then raise exception 'customer A must not see provider B organization'; end if;
 update maaref_rls_test.service_requests set summary='unauthorized' where id='22222222-2222-4222-8222-222222222222';
 get diagnostics v_rows=row_count; if v_rows<>0 then raise exception 'customer A must not update provider B request'; end if;
 begin
  insert into maaref_rls_test.service_requests(id,organization_id,created_by,summary)
  values('88888888-8888-4888-8888-888888888888','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','20000000-0000-4000-8000-000000000002','forged');
  raise exception 'customer A must not forge created_by';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role; commit;


-- A signed-in user with no organization membership must not receive the marketplace feed.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000004',true);
do $body$ begin
 if exists(select 1 from maaref_rls_test.service_requests) then raise exception 'non-member customer must not see marketplace requests'; end if;
 if exists(select 1 from maaref_rls_test.organizations) then raise exception 'non-member customer must not see organizations'; end if;
end $body$;
reset role; commit;

-- Provider B sees untargeted + B-targeted service requests, but not C-targeted or food orders.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000002',true);
do $$ begin
 if not exists(select 1 from maaref_rls_test.service_requests where id='33333333-3333-4333-8333-333333333333') then raise exception 'provider B must see untargeted service request'; end if;
 if not exists(select 1 from maaref_rls_test.service_requests where id='44444444-4444-4444-8444-444444444444') then raise exception 'provider B must see its targeted request'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='55555555-5555-4555-8555-555555555555') then raise exception 'provider B must not see C-targeted request'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='66666666-6666-4666-8666-666666666666') then raise exception 'company provider must not see food orders'; end if;
 if exists(select 1 from maaref_rls_test.service_requests where id='11111111-1111-4111-8111-111111111111') then raise exception 'provider B must not see customer A private request'; end if;
end $$;
reset role; commit;

-- Provider C cannot see B-targeted requests.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000003',true);
do $$ begin
 if exists(select 1 from maaref_rls_test.service_requests where id='44444444-4444-4444-8444-444444444444') then raise exception 'provider C must not see B-targeted request'; end if;
 if not exists(select 1 from maaref_rls_test.service_requests where id='55555555-5555-4555-8555-555555555555') then raise exception 'provider C must see its own targeted request'; end if;
end $$;
reset role; commit;

drop schema maaref_rls_test cascade;
select 'Maaref tenant and provider RLS isolation smoke test passed' as result;
