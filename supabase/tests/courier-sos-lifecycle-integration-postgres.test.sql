\set ON_ERROR_STOP on
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.courier_sos_alerts(
 id uuid primary key,courier_user_id uuid,courier_source text,organization_id uuid,
 latitude double precision,longitude double precision,details text,status text,
 created_at timestamptz default now(),acknowledged_by uuid,acknowledged_at timestamptz,
 resolution_note text,resolved_at timestamptz
);
create table public.test_sos_notifications(user_id uuid,idempotency_key text,title text,body text);
create or replace function private.is_platform_admin()
returns boolean language sql stable as $$
 select auth.uid()='00000000-0000-4000-8000-000000000001'::uuid
$$;
create or replace function private.queue_maaref_notification(
 p_user_id uuid,p_key text,p_type text,p_title text,p_body text,p_target text,p_payload jsonb
) returns void language plpgsql as $$
begin
 insert into public.test_sos_notifications(user_id,idempotency_key,title,body)
 values(p_user_id,p_key,p_title,p_body)
 on conflict do nothing;
end;
$$;
alter table public.test_sos_notifications add constraint test_sos_notification_key_uq unique(idempotency_key);

\i supabase/migrations/20270101160000_harden_courier_sos_lifecycle.sql

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002');
insert into public.courier_sos_alerts(
 id,courier_user_id,courier_source,latitude,longitude,details,status
) values(
 '10000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002','platform',30.1,31.2,'حادث','open'
);

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
begin
 if not public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','تم الاستلام') then
  raise exception 'SOS acknowledgement failed';
 end if;
 if not public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','تكرار') then
  raise exception 'idempotent SOS acknowledgement failed';
 end if;
 if not public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','resolved','تم التواصل') then
  raise exception 'SOS resolution failed';
 end if;
 if not public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','resolved','تكرار') then
  raise exception 'idempotent SOS resolution failed';
 end if;
 begin
  perform public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','إعادة فتح');
  raise exception 'resolved SOS alert was unexpectedly reopened';
 exception when sqlstate '55000' then null;
 end;
end $$;

reset role;
do $$
begin
 if (select status from public.courier_sos_alerts where id='10000000-0000-4000-8000-000000000001')<>'resolved' then
  raise exception 'SOS final state not persisted';
 end if;
 if (select count(*) from public.test_sos_notifications)<>2 then
  raise exception 'SOS notifications must be queued once per distinct state transition';
 end if;
 if exists(select 1 from public.test_sos_notifications where user_id<>'00000000-0000-4000-8000-000000000002') then
  raise exception 'SOS notification was not addressed to the reporting courier';
 end if;
end $$;
\echo 'Courier SOS lifecycle tests passed.'
