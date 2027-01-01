\set ON_ERROR_STOP on

create extension if not exists pgcrypto;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role service_role nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;

create table auth.users(id uuid primary key,email text);
create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
create or replace function auth.jwt()
returns jsonb language sql stable
as $$ select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb) $$;

create table public.memberships(
  organization_id uuid not null,
  user_id uuid not null,
  member_role text not null
);

create table public.maaref_temp_courier_bookings(
  id uuid primary key,
  title text not null,
  city text,
  area text,
  requester_user_id uuid not null,
  requester_kind text not null,
  requester_organization_id uuid,
  selected_courier_user_id uuid,
  status text not null,
  checked_out_at timestamptz,
  updated_at timestamptz not null default now()
);

create table public.maaref_temp_courier_attendance(
  booking_id uuid not null,
  work_date date not null,
  checked_in_at timestamptz,
  checked_out_at timestamptz
);

grant select on public.memberships to authenticated;
grant select on public.maaref_temp_courier_bookings to authenticated;

create table public.maaref_temp_courier_settlements(
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null,
  status text not null,
  updated_at timestamptz not null default now()
);

create table public.maaref_temp_courier_events(
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null,
  actor_user_id uuid,
  event_type text not null,
  details jsonb not null default '{}'::jsonb
);

create table public.test_maaref_notifications(
  user_id uuid not null,
  idempotency_key text not null,
  category text not null,
  title text not null,
  body text not null,
  target text not null,
  payload jsonb not null,
  unique(user_id,idempotency_key)
);

create or replace function private.queue_maaref_notification(
  p_user_id uuid,
  p_key text,
  p_category text,
  p_title text,
  p_body text,
  p_target text,
  p_payload jsonb
)
returns void language plpgsql security definer set search_path=''
as $$
begin
  insert into public.test_maaref_notifications(user_id,idempotency_key,category,title,body,target,payload)
  values(p_user_id,p_key,p_category,p_title,p_body,p_target,p_payload)
  on conflict(user_id,idempotency_key) do nothing;
end;
$$;

\i supabase/migrations/20261204003405_maaref_temp_courier_sos_alert.sql
\i supabase/migrations/20261213140950_restore_temp_courier_tracking_and_booking_actions.sql

insert into auth.users(id,email) values
 ('00000000-0000-4000-8000-000000000001','mohamed01111881242@gmail.com'),
 ('00000000-0000-4000-8000-000000000002','courier@example.test'),
 ('00000000-0000-4000-8000-000000000003','requester@example.test'),
 ('00000000-0000-4000-8000-000000000004','outsider@example.test');

insert into public.memberships(organization_id,user_id,member_role)
values('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','owner');

insert into public.maaref_temp_courier_bookings(
 id,title,city,area,requester_user_id,requester_kind,requester_organization_id,
 selected_courier_user_id,status
) values
 ('20000000-0000-4000-8000-000000000001','حجز اختبار 1','القاهرة','العبور','00000000-0000-4000-8000-000000000003','customer',null,'00000000-0000-4000-8000-000000000002','active'),
 ('20000000-0000-4000-8000-000000000002','حجز اختبار 2','القاهرة','العبور','00000000-0000-4000-8000-000000000003','organization','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','booked'),
 ('20000000-0000-4000-8000-000000000003','حجز اختبار 3','القاهرة','العبور','00000000-0000-4000-8000-000000000003','customer',null,'00000000-0000-4000-8000-000000000002','active');

insert into public.maaref_temp_courier_settlements(booking_id,status)
values
 ('20000000-0000-4000-8000-000000000001','pending'),
 ('20000000-0000-4000-8000-000000000002','pending'),
 ('20000000-0000-4000-8000-000000000003','pending');

do $grant$
begin
  if not has_function_privilege('authenticated','public.trigger_temp_courier_sos(uuid,double precision,double precision,text)'::regprocedure,'EXECUTE')
     or not has_function_privilege('authenticated','public.cancel_temp_courier_booking(uuid,text)'::regprocedure,'EXECUTE')
     or not has_function_privilege('authenticated','public.confirm_temp_courier_booking(uuid)'::regprocedure,'EXECUTE')
     or not has_function_privilege('authenticated','public.get_temp_courier_live_location(uuid)'::regprocedure,'EXECUTE')
     or not has_function_privilege('authenticated','public.update_temp_courier_live_location(uuid,double precision,double precision,double precision)'::regprocedure,'EXECUTE') then
    raise exception 'Temporary courier RPC grants are incomplete';
  end if;
end
$grant$;

-- An unassigned user and invalid GPS coordinates must not create an SOS record.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
select set_config('request.jwt.claims','{"email":"outsider@example.test"}',false);
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.trigger_temp_courier_sos('20000000-0000-4000-8000-000000000001',30.1,31.2,'غير مسند');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'Unassigned user unexpectedly triggered SOS'; end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
select set_config('request.jwt.claims','{"email":"courier@example.test"}',false);
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.trigger_temp_courier_sos('20000000-0000-4000-8000-000000000001',91,31.2,'إحداثيات غير صالحة');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'Invalid GPS coordinates unexpectedly accepted'; end if;
end
$$;

-- Assigned courier SOS persists evidence, pauses booking/settlement and notifies both parties.
do $$
declare v_result jsonb; v_incident uuid;
begin
  v_result := public.trigger_temp_courier_sos(
    '20000000-0000-4000-8000-000000000001',30.123,31.456,'حالة طوارئ اختبارية'
  );
  if v_result->>'status' <> 'sos_sent' then raise exception 'SOS response status is incorrect'; end if;
  v_incident := (v_result->>'incident_id')::uuid;
  perform set_config('test.temp_sos_incident',v_incident::text,false);

  if (select status from public.maaref_temp_courier_bookings where id='20000000-0000-4000-8000-000000000001') <> 'disputed' then
    raise exception 'Booking was not paused as disputed';
  end if;
  if (select status from public.maaref_temp_courier_settlements where booking_id='20000000-0000-4000-8000-000000000001') <> 'disputed' then
    raise exception 'Pending settlement was not frozen';
  end if;
  if not exists (
    select 1 from public.maaref_temp_courier_incidents
    where id=v_incident and status='open' and status_before_dispute='active'
      and evidence @> '[{"latitude":30.123,"longitude":31.456}]'::jsonb
  ) then raise exception 'SOS incident or GPS evidence was not persisted'; end if;
  if (select count(*) from public.test_maaref_notifications where idempotency_key like 'temp_sos:'||v_incident::text||'%') <> 2 then
    raise exception 'SOS notifications were not queued for requester and platform owner';
  end if;
end
$$;

set role authenticated;
-- Participants can read the incident; unrelated accounts cannot.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
select set_config('request.jwt.claims','{"email":"requester@example.test"}',false);
do $$
begin
  if (select count(*) from public.maaref_temp_courier_incidents where id=current_setting('test.temp_sos_incident')::uuid) <> 1 then
    raise exception 'Requester could not read their booking incident';
  end if;
end
$$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
select set_config('request.jwt.claims','{"email":"outsider@example.test"}',false);
do $$
begin
  if (select count(*) from public.maaref_temp_courier_incidents where id=current_setting('test.temp_sos_incident')::uuid) <> 0 then
    raise exception 'Unrelated account can read a private incident';
  end if;
end
$$;

reset role;
-- Only the primary platform owner can list and resolve incidents.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"email":"mohamed01111881242@gmail.com"}',false);
do $$
begin
  if (select count(*) from public.admin_list_temp_courier_incidents()) <> 1 then
    raise exception 'Primary owner incident queue did not return the open incident';
  end if;
  perform public.admin_resolve_temp_courier_incident(current_setting('test.temp_sos_incident')::uuid,'resume','تمت المراجعة واستئناف الحجز');
  if (select status from public.maaref_temp_courier_bookings where id='20000000-0000-4000-8000-000000000001') <> 'active' then
    raise exception 'Resume decision did not restore the previous booking state';
  end if;
  if (select status from public.maaref_temp_courier_settlements where booking_id='20000000-0000-4000-8000-000000000001') <> 'pending' then
    raise exception 'Resume decision did not release the settlement hold';
  end if;
end
$$;

-- Cancellation reverses a disputed booking and its pending settlement exactly once.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
select set_config('request.jwt.claims','{"email":"courier@example.test"}',false);
do $$
declare v_result jsonb; v_incident uuid;
begin
  v_result:=public.trigger_temp_courier_sos('20000000-0000-4000-8000-000000000002',30.2,31.5,'اختبار إلغاء');
  v_incident:=(v_result->>'incident_id')::uuid;
  perform set_config('test.temp_sos_cancel_incident',v_incident::text,false);
end
$$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"email":"mohamed01111881242@gmail.com"}',false);
do $$
begin
  perform public.admin_resolve_temp_courier_incident(current_setting('test.temp_sos_cancel_incident')::uuid,'cancel','تم إلغاء الحجز بعد المراجعة');
  if (select status from public.maaref_temp_courier_bookings where id='20000000-0000-4000-8000-000000000002') <> 'cancelled' then
    raise exception 'Cancel decision did not cancel the booking';
  end if;
  if (select status from public.maaref_temp_courier_settlements where booking_id='20000000-0000-4000-8000-000000000002') <> 'cancelled' then
    raise exception 'Cancel decision did not cancel the pending settlement';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
select set_config('request.jwt.claims','{"email":"courier@example.test"}',false);
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.trigger_temp_courier_sos('20000000-0000-4000-8000-000000000002',30.2,31.5,'إعادة SOS بعد الإلغاء');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'Cancelled booking unexpectedly accepted a new SOS'; end if;
end
$$;

-- Completion is allowed only after final check-out has been recorded.
do $$
declare v_result jsonb; v_incident uuid; v_failed boolean := false;
begin
  v_result:=public.trigger_temp_courier_sos('20000000-0000-4000-8000-000000000003',30.3,31.6,'اختبار إكمال');
  v_incident:=(v_result->>'incident_id')::uuid;
  perform set_config('test.temp_sos_complete_incident',v_incident::text,false);
end
$$;
update public.maaref_temp_courier_bookings
set checked_out_at=now()
where id='20000000-0000-4000-8000-000000000003';
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"email":"mohamed01111881242@gmail.com"}',false);
do $$
begin
  perform public.admin_resolve_temp_courier_incident(current_setting('test.temp_sos_complete_incident')::uuid,'complete','اكتمل العمل بعد التحقق');
  if (select status from public.maaref_temp_courier_bookings where id='20000000-0000-4000-8000-000000000003') <> 'completed' then
    raise exception 'Completion decision failed after check-out';
  end if;
end
$$;

\echo 'Maaref temporary courier SOS and incident lifecycle tests passed.'
