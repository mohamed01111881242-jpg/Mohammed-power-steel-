\set ON_ERROR_STOP on
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.organizations(id uuid primary key,account_type text);
create table public.memberships(organization_id uuid,user_id uuid,primary key(organization_id,user_id));
create or replace function private.is_org_member(p_org uuid)
returns boolean language sql stable as $$
 select exists(select 1 from public.memberships m where m.organization_id=p_org and m.user_id=auth.uid())
$$;
create or replace function private.has_org_role(p_org uuid,p_roles text[])
returns boolean language sql stable as $$
 select auth.uid()='00000000-0000-4000-8000-000000000001'::uuid
  and exists(select 1 from public.organizations o where o.id=p_org and o.account_type='delivery_company')
$$;
create or replace function private.queue_maaref_notification(uuid,text,text,text,text,text,jsonb)
returns void language plpgsql as $notify$ begin return; end; $notify$;

create table public.courier_wallet_ledger(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 courier_user_id uuid not null,
 delivery_request_id uuid,
 entry_type text not null check(entry_type in ('earning','bonus','debt','deduction','payout','adjustment','reversal')),
 amount_egp numeric(12,2) not null check(amount_egp<>0),
 status text not null default 'pending_review' check(status in ('pending_review','posted','reversed','disputed')),
 description text not null,idempotency_key text,created_by uuid,created_at timestamptz not null default now(),
 reviewed_by uuid,reviewed_at timestamptz,reversal_of uuid references public.courier_wallet_ledger(id),
 unique(organization_id,idempotency_key)
);
create table public.platform_courier_wallet_ledger(
 id uuid primary key default gen_random_uuid(),courier_user_id uuid not null references auth.users(id),
 delivery_request_id uuid,entry_type text not null check(entry_type in ('earning','bonus','adjustment','deduction')),
 amount_egp numeric(12,2) not null check(amount_egp>0),
 status text not null default 'pending' check(status in ('pending','approved','paid','reversed')),
 description text not null default '',created_at timestamptz default now()
);
alter table public.platform_courier_wallet_ledger enable row level security;
grant select on public.platform_courier_wallet_ledger to authenticated;
create policy platform_wallet_select_own on public.platform_courier_wallet_ledger
 for select to authenticated using(courier_user_id=auth.uid());
create table public.platform_courier_profiles(
 user_id uuid primary key references auth.users(id),display_name text,phone text,approval_status text
);
create table public.platform_courier_payout_requests(
 id uuid primary key default gen_random_uuid(),courier_user_id uuid not null references auth.users(id),
 amount_egp numeric(12,2) not null check(amount_egp>0),note text not null default '',
 status text not null default 'pending' check(status in ('pending','approved','rejected','paid')),
 reviewed_by uuid references auth.users(id),reviewed_at timestamptz,review_note text not null default '',
 paid_at timestamptz,created_at timestamptz not null default now()
);
alter table public.platform_courier_payout_requests enable row level security;
grant select on public.platform_courier_payout_requests to authenticated;
create policy platform_payout_select_own on public.platform_courier_payout_requests
 for select to authenticated using(courier_user_id=auth.uid());
create or replace function public.admin_check_platform_permission(p_permission text)
returns boolean language sql stable as $$
 select auth.uid()='00000000-0000-4000-8000-000000000001'::uuid
$$;

\i supabase/migrations/20270101170000_courier_wallet_disputes_and_lock_hardening.sql

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003');
insert into public.platform_courier_profiles(user_id,display_name,phone,approval_status)
values('00000000-0000-4000-8000-000000000002','مندوب حر للاختبار','01000000002','approved');
insert into public.platform_courier_wallet_ledger(id,courier_user_id,entry_type,amount_egp,status,description)
values
 ('31000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',30,'approved','أجرة توصيل'),
 ('31000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002','deduction',5,'approved','خصم'),
 ('31000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','bonus',10,'pending','مكافأة معلقة');
\i supabase/migrations/20270101180000_platform_courier_wallet_disputes.sql
insert into public.organizations values
 ('10000000-0000-4000-8000-000000000001','delivery_company'),
 ('10000000-0000-4000-8000-000000000002','delivery_company');
insert into public.memberships values
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003'),
 ('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000003');
insert into public.courier_wallet_ledger(id,organization_id,courier_user_id,entry_type,amount_egp,status,description,idempotency_key)
values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',25,'posted','أجرة توصيل','earning-1'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','deduction',-5,'posted','خصم','deduction-1'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','bonus',8,'pending_review','مكافأة معلقة','bonus-1'),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002','bonus',12,'pending_review','مكافأة معلقة أخرى','bonus-2');

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
declare v_dispute uuid;v_rows integer;
begin
 v_dispute:=public.create_my_courier_wallet_dispute(
  '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','قيمة الاستحقاق المسجلة غير مطابقة للطلب'
 );
 if not exists(select 1 from public.list_my_courier_wallet_entries('10000000-0000-4000-8000-000000000001') e
  where e.id='20000000-0000-4000-8000-000000000001' and e.status='disputed' and e.dispute_id=v_dispute) then
  raise exception 'disputed ledger entry was not frozen or visible through the courier RPC';
 end if;
 begin
  perform public.create_my_courier_wallet_dispute(
   '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','اعتراض مكرر على نفس الحركة'
  );
  raise exception 'duplicate dispute was unexpectedly accepted';
 exception when sqlstate '55000' then null;
 end;
 if not exists(select 1 from public.list_my_courier_wallet_entries('10000000-0000-4000-8000-000000000001') e where e.id='20000000-0000-4000-8000-000000000001' and e.dispute_id=v_dispute and e.dispute_status='open') then
  raise exception 'courier dispute history was not returned';
 end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
do $$
begin
 begin
  perform public.create_my_courier_wallet_dispute(
   '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','محاولة اعتراض على حركة مندوب آخر'
  );
  raise exception 'another courier disputed a ledger entry they do not own';
 exception when insufficient_privilege then null;
 end;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare v_dispute uuid;
begin
 select d.dispute_id into v_dispute
 from public.list_company_courier_wallet_disputes('10000000-0000-4000-8000-000000000001') d
 where d.ledger_entry_id='20000000-0000-4000-8000-000000000001';
 if v_dispute is null or not public.review_company_courier_wallet_dispute(
  v_dispute,'reverse','ثبت وجود خطأ وتم عكس القيد'
 ) then raise exception 'dispute reversal returned false'; end if;
end $$;

reset role;
do $$
begin
 if (select status from public.courier_wallet_ledger where id='20000000-0000-4000-8000-000000000001')<>'reversed' then
  raise exception 'original ledger entry was not marked reversed';
 end if;
 if (select amount_egp from public.courier_wallet_ledger where reversal_of='20000000-0000-4000-8000-000000000001' and status='posted')<>-25 then
  raise exception 'reversal entry must offset the original amount exactly';
 end if;
 if (select count(*) from public.courier_wallet_ledger where reversal_of='20000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'a single dispute must create exactly one reversal entry';
 end if;
end $$;

-- Replaying the same decision is idempotent and must not create a second reversal.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare v_dispute uuid;
begin
 select d.dispute_id into v_dispute
 from public.list_company_courier_wallet_disputes('10000000-0000-4000-8000-000000000001') d
 where d.ledger_entry_id='20000000-0000-4000-8000-000000000001';
 perform public.review_company_courier_wallet_dispute(v_dispute,'reverse','إعادة إرسال نفس القرار');
end $$;
reset role;
do $$
begin
 if (select count(*) from public.courier_wallet_ledger where reversal_of='20000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'idempotent dispute replay duplicated the reversal';
 end if;
end $$;

-- A pending review entry must return to pending_review when the company upholds it.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
declare v_dispute uuid;
begin
 v_dispute:=public.create_my_courier_wallet_dispute(
  '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000003','المكافأة المعلقة لا تطابق شروط الحملة'
 );
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
 if not public.review_company_courier_wallet_dispute(v_dispute,'uphold','الحركة صحيحة وتظل قيد المراجعة') then
  raise exception 'uphold decision returned false';
 end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
 if not exists(select 1 from public.list_my_courier_wallet_entries('10000000-0000-4000-8000-000000000001') e
  where e.id='20000000-0000-4000-8000-000000000003' and e.status='pending_review' and e.dispute_status='resolved_upheld') then
  raise exception 'upholding dispute did not restore the original pending state';
 end if;
end $$;

-- Reversing a pending_review amount must not create a posted debit because it never entered the posted balance.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
declare v_dispute uuid;
begin
 v_dispute:=public.create_my_courier_wallet_dispute(
  '10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000004','قيمة المكافأة المعلقة غير مستحقة وفق شروط الحملة'
 );
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
 perform public.review_company_courier_wallet_dispute(v_dispute,'reverse','تم رفض المكافأة قبل ترحيلها');
end $$;
reset role;
do $$
begin
 if (select status from public.courier_wallet_ledger where id='20000000-0000-4000-8000-000000000004')<>'reversed' then
  raise exception 'pending entry should be marked reversed';
 end if;
 if exists(select 1 from public.courier_wallet_ledger where reversal_of='20000000-0000-4000-8000-000000000004') then
  raise exception 'a pending, never-posted entry must not create a posted reversal debit';
 end if;
end $$;

-- The symmetric account-lock triggers must remain attached to both ledger sources.
reset role;
do $$
begin
 if not exists(select 1 from pg_trigger where tgname='company_courier_wallet_ledger_lock' and not tgisinternal) then
  raise exception 'company wallet lock trigger is missing';
 end if;
 if not exists(select 1 from pg_trigger where tgname='platform_courier_wallet_ledger_lock' and not tgisinternal) then
  raise exception 'platform wallet lock trigger is missing';
 end if;
end $$;
reset role;
\echo 'Courier wallet dispute and lock hardening tests passed.'
