\set ON_ERROR_STOP on

do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;

create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.courier_sos_alerts(
 id uuid primary key,
 courier_user_id uuid not null,
 courier_source text not null,
 organization_id uuid,
 latitude double precision not null,
 longitude double precision not null,
 details text not null,
 status text not null,
 created_at timestamptz not null default now(),
 acknowledged_by uuid,
 acknowledged_at timestamptz,
 resolution_note text,
 resolved_at timestamptz
);
create table public.platform_admin_audit_log(
 id uuid primary key default gen_random_uuid(),
 actor_user_id uuid not null,
 action text not null,
 entity_type text not null,
 entity_id uuid not null,
 details jsonb not null,
 created_at timestamptz not null default now()
);
create table public.maaref_notifications(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null,
 event_key text not null,
 category text not null,
 title text not null,
 body text not null,
 target_path text not null,
 payload jsonb not null default '{}'::jsonb,
 unique(user_id,event_key)
);
create table public.maaref_notification_jobs(
 id uuid primary key default gen_random_uuid(),
 notification_id uuid not null references public.maaref_notifications(id),
 user_id uuid not null,
 channel text not null,
 unique(notification_id,channel)
);

create or replace function private.has_platform_permission(p_permission text)
returns boolean language sql stable as $$
 select coalesce(current_setting('test.sos_admin',true)='true',false)
$$;
create or replace function public.admin_check_platform_permission(p_permission text)
returns boolean language sql stable set search_path='' as $$
 select coalesce(private.has_platform_permission(p_permission),false)
$$;
create or replace function private.queue_maaref_notification(
 p_user_id uuid,p_event_key text,p_category text,p_title text,p_body text,p_target_path text,p_payload jsonb default '{}'::jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 if p_user_id is null then return null; end if;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(p_user_id,p_event_key,p_category,p_title,p_body,p_target_path,coalesce(p_payload,'{}'::jsonb))
 on conflict(user_id,event_key) do nothing returning id into v_id;
 if v_id is not null then
  insert into public.maaref_notification_jobs(notification_id,user_id,channel)
  values(v_id,p_user_id,'push'),(v_id,p_user_id,'whatsapp')
  on conflict(notification_id,channel) do nothing;
 end if;
 return v_id;
end;
$$;

\i /tmp/courier-sos-production-hardening.sql

insert into public.courier_sos_alerts(id,courier_user_id,courier_source,latitude,longitude,details,status)
values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','platform',30.1,31.2,'حادث','open'),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','platform',30.2,31.3,'مساعدة','open');

select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000001',false);
select set_config('test.sos_admin','true',false);
do $$
begin
 if not has_function_privilege('authenticated','public.admin_resolve_courier_sos_alert(uuid,text,text)','EXECUTE') then
  raise exception 'authenticated must be allowed to call the SOS RPC';
 end if;
 if has_function_privilege('anon','public.admin_resolve_courier_sos_alert(uuid,text,text)','EXECUTE') then
  raise exception 'anon must not be allowed to call the SOS RPC';
 end if;
end $$;

set role authenticated;
select public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','تم الاستلام');
select public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','تكرار');
select public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','resolved','تم التواصل');
select public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','resolved','تكرار');
select public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000002','false_alarm','تمت المراجعة');
do $sos_test$
begin
 begin
  perform public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001',null,'حالة فارغة');
  raise exception 'null SOS status was unexpectedly accepted';
 exception when sqlstate '22023' then null;
 end;
 begin
  perform public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','acknowledged','إعادة فتح');
  raise exception 'resolved alert was unexpectedly reopened';
 exception when sqlstate '55000' then null;
 end;
 begin
  perform public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000002','resolved','تغيير حالة إنذار مغلق');
  raise exception 'false alarm was unexpectedly reopened';
 exception when sqlstate '55000' then null;
 end;
end $sos_test$;
reset role;

select set_config('test.sos_admin','false',false);
set role authenticated;
do $$
begin
 begin
  perform public.admin_resolve_courier_sos_alert('10000000-0000-4000-8000-000000000001','resolved','محاولة دون صلاحية');
  raise exception 'unauthorized caller unexpectedly changed SOS status';
 exception when sqlstate '42501' then null;
 end;
end $$;
reset role;

do $$
begin
 if (select status from public.courier_sos_alerts where id='10000000-0000-4000-8000-000000000001')<>'resolved' then
  raise exception 'resolved alert state mismatch';
 end if;
 if (select status from public.courier_sos_alerts where id='10000000-0000-4000-8000-000000000002')<>'false_alarm' then
  raise exception 'false_alarm state mismatch';
 end if;
 if (select count(*) from public.maaref_notifications)<>3 then
  raise exception 'expected exactly one notification per distinct state transition';
 end if;
 if (select count(*) from public.maaref_notification_jobs)<>6 then
  raise exception 'expected push and whatsapp jobs exactly once per notification';
 end if;
 if (select count(*) from public.platform_admin_audit_log)<>3 then
  raise exception 'expected audit log only for the three actual transitions';
 end if;
 if exists(select 1 from public.maaref_notifications where user_id not in ('20000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002')) then
  raise exception 'notification recipient mismatch';
 end if;
end $$;

\echo 'Courier SOS production-compatible hardening regression passed.'
