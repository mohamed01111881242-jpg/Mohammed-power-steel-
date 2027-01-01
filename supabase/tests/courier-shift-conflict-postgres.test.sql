-- Disposable PostgreSQL integration tests for concurrent courier shift approval guards.
\set ON_ERROR_STOP on

do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.courier_shift_requests(
 id uuid primary key,
 requester_user_id uuid not null,
 counterpart_user_id uuid,
 courier_source text not null,
 organization_id uuid,
 request_type text not null,
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 status text not null,
 reviewed_by uuid,
 reviewed_at timestamptz,
 review_note text,
 updated_at timestamptz not null default now()
);
create table public.platform_courier_leave_requests(
 courier_user_id uuid,status text,starts_at timestamptz,ends_at timestamptz
);
create table public.courier_leave_requests(
 organization_id uuid,courier_user_id uuid,status text,starts_at timestamptz,ends_at timestamptz
);
create or replace function private.is_platform_admin()
returns boolean language sql stable as $$
 select auth.uid()='00000000-0000-4000-8000-000000000001'::uuid
$$;
create or replace function private.queue_maaref_notification(
 uuid,text,text,text,text,text,jsonb
) returns void language plpgsql as $notify$ begin return; end; $notify$;

create or replace function public.test_shift_status(p_id uuid)
returns text language sql security definer set search_path=''
as $test$ select s.status from public.courier_shift_requests s where s.id=p_id $test$;

\i supabase/migrations/20270101100000_prevent_overlapping_courier_shift_approvals.sql

insert into auth.users(id) values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003'),
 ('00000000-0000-4000-8000-000000000004'),
 ('00000000-0000-4000-8000-000000000005'),
 ('00000000-0000-4000-8000-000000000006'),
 ('00000000-0000-4000-8000-000000000007'),
 ('00000000-0000-4000-8000-000000000008');

insert into public.courier_shift_requests(
 id,requester_user_id,counterpart_user_id,courier_source,organization_id,
 request_type,starts_at,ends_at,status
) values
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',null,'platform',null,'extra_shift',now()+interval '2 days',now()+interval '2 days 2 hours','pending_admin'),
 ('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002',null,'platform',null,'extra_shift',now()+interval '2 days 1 hour',now()+interval '2 days 3 hours','pending_admin'),
 ('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000003',null,'platform',null,'extra_shift',now()+interval '4 days',now()+interval '4 days 2 hours','pending_admin'),
 ('10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000004',null,'platform',null,'extra_shift',now()+interval '5 days',now()+interval '5 days 2 hours','pending_admin'),
 ('10000000-0000-4000-8000-000000000005','00000000-0000-4000-8000-000000000005',null,'company','20000000-0000-4000-8000-000000000001','extra_shift',now()+interval '6 days',now()+interval '6 days 2 hours','pending_admin'),
 ('10000000-0000-4000-8000-000000000006','00000000-0000-4000-8000-000000000006','00000000-0000-4000-8000-000000000007','platform',null,'swap_shift',now()+interval '7 days',now()+interval '7 days 2 hours','pending_admin');

insert into public.platform_courier_leave_requests values
 ('00000000-0000-4000-8000-000000000004','approved',now()+interval '5 days',now()+interval '5 days 3 hours');
insert into public.courier_leave_requests values
 ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000005','approved',now()+interval '6 days',now()+interval '6 days 3 hours');
insert into public.platform_courier_leave_requests values
 ('00000000-0000-4000-8000-000000000007','approved',now()+interval '7 days',now()+interval '7 days 3 hours');

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);

do $$
begin
 -- A valid extra shift is approved.
 if not public.admin_review_courier_shift_request(
  '10000000-0000-4000-8000-000000000001','approved','اختبار'
 ) then raise exception 'valid shift approval returned false'; end if;

 -- An overlapping approved shift for the same courier is rejected and remains pending.
 begin
  perform public.admin_review_courier_shift_request(
   '10000000-0000-4000-8000-000000000002','approved','اختبار تعارض'
  );
  raise exception 'overlapping approved courier shift was unexpectedly accepted';
 exception when sqlstate '23P01' then null;
 end;
 if public.test_shift_status('10000000-0000-4000-8000-000000000002')<>'pending_admin' then
  raise exception 'conflicting shift request should remain pending for admin review';
 end if;

 -- A different courier with no conflicts can still be approved.
 if not public.admin_review_courier_shift_request(
  '10000000-0000-4000-8000-000000000003','approved',''
 ) then raise exception 'unrelated courier shift approval failed'; end if;

 -- Platform-free courier approved leave blocks an extra shift.
 begin
  perform public.admin_review_courier_shift_request(
   '10000000-0000-4000-8000-000000000004','approved',''
  );
  raise exception 'platform courier shift overlapping approved leave was unexpectedly accepted';
 exception when sqlstate '23P01' then null;
 end;

 -- Company courier approved leave blocks an extra shift.
 begin
  perform public.admin_review_courier_shift_request(
   '10000000-0000-4000-8000-000000000005','approved',''
  );
  raise exception 'company courier shift overlapping approved leave was unexpectedly accepted';
 exception when sqlstate '23P01' then null;
 end;

 -- The counterpart who accepted a swap cannot be scheduled while on approved leave.
 begin
  perform public.admin_review_courier_shift_request(
   '10000000-0000-4000-8000-000000000006','approved',''
  );
  raise exception 'swap counterpart on approved leave was unexpectedly assigned';
 exception when sqlstate '23P01' then null;
 end;
end $$;

reset role;
\echo 'Courier shift conflict PostgreSQL tests passed.'
