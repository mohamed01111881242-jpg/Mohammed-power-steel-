-- Overdue alerts notify platform owners and active delivery-authorized staff once each.
begin;
create or replace function private.is_platform_admin()
returns boolean language sql stable
as $$
  select auth.uid() is not null
     and auth.uid()=nullif(current_setting('test.platform_admin_id',true),'')::uuid
$$;

create table if not exists public.platform_admins(user_id uuid primary key references auth.users(id) on delete cascade);
create table if not exists public.platform_admin_staff(
  user_id uuid primary key references auth.users(id) on delete cascade,
  permissions text[] not null default '{}',
  is_active boolean not null default true
);
create table if not exists public.maaref_notifications(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  event_key text not null,
  category text not null,
  title text not null,
  body text not null,
  target_path text not null,
  payload jsonb not null default '{}'::jsonb,
  unique(user_id,event_key)
);
create or replace function private.queue_maaref_notification(
  p_user_id uuid,p_event_key text,p_category text,p_title text,p_body text,p_target_path text,p_payload jsonb default '{}'::jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(p_user_id,p_event_key,p_category,p_title,p_body,p_target_path,coalesce(p_payload,'{}'::jsonb))
  on conflict(user_id,event_key) do nothing returning id into v_id;
  return v_id;
end;
$$;

do $$
declare
  v_owner uuid:=gen_random_uuid();
  v_staff uuid:=gen_random_uuid();
  v_inactive uuid:=gen_random_uuid();
  v_unrelated uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_courier uuid:=gen_random_uuid();
  v_group uuid:=gen_random_uuid();
  v_alert uuid:=gen_random_uuid();
  v_count integer;
  v_notifications integer;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_owner,'{"display_name":"مالك المنصة"}'),
    (v_staff,'{"display_name":"موظف توصيل"}'),
    (v_inactive,'{"display_name":"موظف متوقف"}'),
    (v_unrelated,'{"display_name":"موظف بلا صلاحية توصيل"}'),
    (v_supervisor,'{"display_name":"مشرف"}'),
    (v_courier,'{"display_name":"مندوب"}');
  insert into public.platform_admins(user_id) values(v_owner);
  insert into public.platform_admin_staff(user_id,permissions,is_active) values
    (v_staff,array['delivery.read'],true),
    (v_inactive,array['delivery.manage'],false),
    (v_unrelated,array['users.read'],true);
  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id)
  values(v_group,'مجموعة اختبار التصعيد','platform',null,v_owner,v_supervisor);
  insert into public.courier_supervisor_attendance_alert_log(
    id,group_id,courier_user_id,supervisor_user_id,work_date,alert_type,created_at,acknowledged_at,acknowledged_by
  ) values(
    v_alert,v_group,v_courier,v_supervisor,date '2026-12-28','missing_after_grace',now()-interval '20 minutes',null,null
  );

  select public.process_courier_supervisor_attendance_escalations(now()) into v_count;
  if v_count<>1 then raise exception 'Expected exactly one escalated alert, got %',v_count; end if;
  select count(*) into v_notifications from public.maaref_notifications
   where event_key like 'courier_attendance_admin_escalation:'||v_alert::text||':%';
  if v_notifications<>2 then raise exception 'Expected owner + delivery staff notifications, got %',v_notifications; end if;
  if not exists(select 1 from public.maaref_notifications where user_id=v_owner and event_key like 'courier_attendance_admin_escalation:'||v_alert::text||':%') then
    raise exception 'Platform owner notification missing';
  end if;
  if not exists(select 1 from public.maaref_notifications where user_id=v_staff and event_key like 'courier_attendance_admin_escalation:'||v_alert::text||':%') then
    raise exception 'Delivery-authorized staff notification missing';
  end if;
  if exists(select 1 from public.maaref_notifications where user_id in(v_inactive,v_unrelated) and event_key like 'courier_attendance_admin_escalation:'||v_alert::text||':%') then
    raise exception 'Inactive or unauthorized staff must not be notified';
  end if;

  select public.process_courier_supervisor_attendance_escalations(now()+interval '2 minutes') into v_count;
  if v_count<>0 then raise exception 'Escalation processor must be idempotent'; end if;
  select count(*) into v_notifications from public.maaref_notifications
   where event_key like 'courier_attendance_admin_escalation:'||v_alert::text||':%';
  if v_notifications<>2 then raise exception 'Repeated processing must not duplicate notifications'; end if;
end $$;
rollback;
