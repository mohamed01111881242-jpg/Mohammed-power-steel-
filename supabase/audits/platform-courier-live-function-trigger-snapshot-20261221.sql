-- READ-ONLY LIVE FUNCTION/TRIGGER CATALOG SNAPSHOT — GENERATED 2026-12-21
-- Source: pg_get_functiondef / pg_get_triggerdef from Supabase project llkxjglbxxsrhagjfhqx.
-- This records CURRENT definitions for platform-courier and platform-delivery functions.
-- It is not the original migration sequence and is not standalone/replay-ready.
-- Catalog ACLs are comments for review; do not infer EXECUTE grants from function body alone.
-- Several functions depend on other public/private tables and helper functions in the repository.
-- Review dependency order and exact ACLs before incorporating into any migration.
-- No production data was exported and no production object was changed.

-- Function: private.audit_courier_admin_table_change()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION private.audit_courier_admin_table_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_old jsonb; v_new jsonb; v_entity uuid;
begin
 if tg_op<>'INSERT' then
  v_old:=to_jsonb(old)-'phone'-'vehicle_plate'-'email'-'current_latitude'-'current_longitude'-'display_name';
 end if;
 if tg_op<>'DELETE' then
  v_new:=to_jsonb(new)-'phone'-'vehicle_plate'-'email'-'current_latitude'-'current_longitude'-'display_name';
 end if;
 v_entity:=coalesce(
  nullif(coalesce(v_new,v_old)->>'id','')::uuid,
  nullif(coalesce(v_new,v_old)->>'user_id','')::uuid,
  nullif(coalesce(v_new,v_old)->>'courier_user_id','')::uuid
 );
 if auth.uid() is not null then
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'courier_admin.'||tg_table_name||'.'||lower(tg_op),tg_table_name,v_entity,
   jsonb_build_object('before',v_old,'after',v_new,'source','supervisor_or_admin'));
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$function$


-- Function: private.capture_courier_geo_monitoring()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION private.capture_courier_geo_monitoring()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := new.user_id;
  v_org uuid;
  v_source text;
  v_lat double precision := new.current_latitude;
  v_lng double precision := new.current_longitude;
  v_available boolean := new.is_available;
  v_group record;
  v_has_zones boolean;
  v_inside boolean;
  v_now timestamptz := coalesce(new.last_seen_at, now());
  v_event uuid;
begin
  if tg_table_name = 'delivery_courier_presence' then
    v_source := 'company';
    v_org := new.organization_id;
  else
    v_source := 'platform';
    v_org := null;
  end if;

  if not v_available then
    update public.courier_monitoring_events
       set resolved_at = coalesce(resolved_at, now()),
           details = case when event_type='zone_exit' then 'تم إيقاف التوفر؛ أُغلق التنبيه.' else 'تم إيقاف التوفر؛ أُغلق تنبيه انقطاع الموقع.' end
     where user_id=v_user and courier_source=v_source
       and organization_id is not distinct from v_org
       and resolved_at is null;
    return new;
  end if;

  if v_now >= now() - interval '60 seconds' then
    update public.courier_monitoring_events
       set resolved_at=now(), details='عاد اتصال الموقع وتم استلام تحديث جديد.'
     where user_id=v_user and courier_source=v_source
       and organization_id is not distinct from v_org
       and event_type='location_stale' and resolved_at is null;
  end if;

  if v_lat is null or v_lng is null then return new; end if;

  for v_group in
    select g.id
      from public.courier_zone_groups g
      join public.courier_zone_group_members m on m.group_id=g.id
     where m.user_id=v_user and g.is_active
       and ((v_source='company' and g.courier_source='company' and g.organization_id=v_org)
         or (v_source='platform' and g.courier_source in ('platform','free') and g.organization_id is null))
  loop
    select exists(select 1 from public.courier_operating_zones z where z.group_id=v_group.id and z.is_active)
      into v_has_zones;
    if not v_has_zones then continue; end if;

    select exists(
      select 1 from public.courier_operating_zones z
       where z.group_id=v_group.id and z.is_active
         and private.courier_point_in_polygon(v_lat,v_lng,z.polygon_coordinates)
    ) into v_inside;

    if v_inside then
      update public.courier_monitoring_events
         set resolved_at=now(), last_seen_at=v_now,
             last_latitude=v_lat,last_longitude=v_lng,
             details='عاد المندوب إلى نطاق التشغيل المحدد.'
       where user_id=v_user and courier_source=v_source
         and organization_id is not distinct from v_org
         and group_id=v_group.id and event_type='zone_exit' and resolved_at is null;
    else
      insert into public.courier_monitoring_events
        (user_id,courier_source,organization_id,group_id,event_type,severity,last_seen_at,last_latitude,last_longitude,details,metadata)
      values
        (v_user,v_source,v_org,v_group.id,'zone_exit','critical',v_now,v_lat,v_lng,
         'المندوب خارج جميع نطاقات التشغيل النشطة المرتبطة بمجموعته.',
         jsonb_build_object('checked_at',now()))
      on conflict do nothing;

      update public.courier_monitoring_events
         set last_seen_at=v_now,last_latitude=v_lat,last_longitude=v_lng,
             severity='critical',
             details='المندوب ما زال خارج جميع نطاقات التشغيل النشطة المرتبطة بمجموعته.'
       where user_id=v_user and courier_source=v_source
         and organization_id is not distinct from v_org
         and group_id=v_group.id and event_type='zone_exit' and resolved_at is null;
    end if;
  end loop;
  return new;
end;
$function$


-- Function: private.enforce_courier_operating_zone_assignment()
-- Owner: postgres
-- Catalog ACL: (default ACL)
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION private.enforce_courier_operating_zone_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_source text;v_org uuid;v_lat double precision;v_lng double precision;v_has_group boolean;
begin
 if tg_table_name='platform_delivery_assignments' then
  v_source:='platform';v_org:=null;
 else
  v_source:='company';v_org:=new.provider_organization_id;
 end if;
 select exists(select 1 from public.courier_zone_group_members m join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  where m.user_id=new.courier_user_id and g.courier_source=v_source and g.organization_id is not distinct from v_org) into v_has_group;
 if not v_has_group then return new;end if;
 select rd.pickup_latitude,rd.pickup_longitude into v_lat,v_lng from public.delivery_route_details rd where rd.delivery_request_id=new.delivery_request_id;
 if v_lat is null or v_lng is null then raise exception 'لا يمكن إسناد الطلب لهذا المندوب قبل تحديد موقع الاستلام على الخريطة';end if;
 if not exists(
  select 1 from public.courier_zone_group_members m
  join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  join public.courier_operating_zones z on z.group_id=g.id and z.is_active
  where m.user_id=new.courier_user_id and g.courier_source=v_source and g.organization_id is not distinct from v_org
   and private.point_in_courier_polygon(v_lat,v_lng,z.polygon_coordinates)
 ) then raise exception 'موقع استلام الطلب خارج جميع مناطق تشغيل مجموعة هذا المندوب';end if;
 return new;
end;$function$


-- Function: private.guard_courier_start_attendance_before_availability()
-- Owner: postgres
-- Catalog ACL: (default ACL)
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION private.guard_courier_start_attendance_before_availability()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_today date := (now() at time zone 'Africa/Cairo')::date;
 v_assignment public.courier_start_assignments%rowtype;
 v_start time;
 v_was_available boolean:=false;
begin
 if tg_op='UPDATE' then v_was_available:=old.is_available; end if;
 if not new.is_available or v_was_available then return new; end if;
 if tg_table_name='delivery_courier_presence' then
  select * into v_assignment from public.courier_start_assignments a
  where a.user_id=new.user_id and a.courier_source='company'
   and a.organization_id=new.organization_id and a.is_active
   and v_today between a.active_from and a.active_until limit 1;
 elsif tg_table_name='platform_courier_presence' then
  select * into v_assignment from public.courier_start_assignments a
  where a.user_id=new.user_id and a.courier_source='platform'
   and a.is_active and v_today between a.active_from and a.active_until limit 1;
 end if;
 if v_assignment.id is null then return new; end if;
 v_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,
  v_assignment.organization_id,v_today,v_assignment.start_time);
 if v_start is null then return new; end if;
 if not exists(select 1 from public.courier_start_attendance atn
  where atn.assignment_id=v_assignment.id and atn.work_date=v_today) then
  raise exception 'يجب تسجيل الحضور من نقطة بداية العمل المحددة قبل تفعيل استقبال المهام';
 end if;
 return new;
end;
$function$


-- Function: private.seed_platform_courier_hours()
-- Owner: postgres
-- Catalog ACL: (default ACL)
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION private.seed_platform_courier_hours()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
 select new.user_id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo' from generate_series(0,6) d
 on conflict(user_id,weekday) do nothing;
 return new;
end;
$function$


-- Function: public.admin_dispatch_next_platform_courier(p_delivery_request_id uuid)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_dispatch_next_platform_courier(p_delivery_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.manage') then
  raise exception 'Delivery manage permission required' using errcode='42501';
 end if;
 if p_delivery_request_id is null then raise exception 'Delivery request is required'; end if;
 v_result:=public.dispatch_next_platform_courier(p_delivery_request_id);
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'delivery.manual_dispatch_attempt','service_request',p_delivery_request_id,
  jsonb_build_object('result',v_result,'source','supervisor_app'));
 return v_result;
end;
$function$


-- Function: public.admin_list_platform_courier_leaves()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_list_platform_courier_leaves()
 RETURNS TABLE(id uuid, courier_user_id uuid, display_name text, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, reason text, status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select l.id,l.courier_user_id,p.display_name,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.created_at
 from public.platform_courier_leave_requests l join public.platform_courier_profiles p on p.user_id=l.courier_user_id
 order by case when l.status='pending' then 0 else 1 end,l.created_at desc limit 100;
end;
$function$


-- Function: public.admin_list_platform_courier_payouts()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_list_platform_courier_payouts()
 RETURNS TABLE(id uuid, courier_user_id uuid, display_name text, phone text, amount_egp numeric, note text, status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('finance.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select p.id,p.courier_user_id,c.display_name,c.phone,p.amount_egp,p.note,p.status,p.created_at
 from public.platform_courier_payout_requests p join public.platform_courier_profiles c on c.user_id=p.courier_user_id
 order by case p.status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc limit 100;
end;
$function$


-- Function: public.admin_list_platform_couriers()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_list_platform_couriers()
 RETURNS TABLE(user_id uuid, display_name text, phone text, vehicle_type text, service_areas text[], approval_status text, is_available boolean, current_city text, last_seen_at timestamp with time zone, current_latitude double precision, current_longitude double precision, active_tasks bigint, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,pr.current_latitude,pr.current_longitude,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 order by case p.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc;
end;
$function$


-- Function: public.admin_list_platform_delivery_assignments()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_list_platform_delivery_assignments()
 RETURNS TABLE(assignment_id uuid, delivery_request_id uuid, request_title text, request_city text, courier_user_id uuid, courier_name text, status text, offered_at timestamp with time zone, attempt_expires_at timestamp with time zone, attempt_number integer, delivery_priority text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('delivery.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select a.id,a.delivery_request_id,r.title,r.city,a.courier_user_id,p.display_name,a.status,a.offered_at,
  d.expires_at,d.attempt_number,r.delivery_priority
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 join public.platform_courier_profiles p on p.user_id=a.courier_user_id
 left join lateral (select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id order by x.attempt_number desc limit 1) d on true
 order by a.updated_at desc limit 100;
end;
$function$


-- Function: public.admin_post_platform_courier_wallet_entry(p_user_id uuid, p_entry_type text, p_amount_egp numeric, p_description text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_post_platform_courier_wallet_entry(p_user_id uuid, p_entry_type text, p_amount_egp numeric, p_description text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
 if not public.admin_check_platform_permission('finance.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_entry_type not in ('earning','bonus','adjustment','deduction') or p_amount_egp is null or p_amount_egp<=0 then raise exception 'نوع أو مبلغ الحركة غير صحيح'; end if;
 if not exists(select 1 from public.platform_courier_profiles where user_id=p_user_id) then raise exception 'مندوب معارف غير موجود'; end if;
 insert into public.platform_courier_wallet_ledger(courier_user_id,entry_type,amount_egp,status,description)
 values(p_user_id,p_entry_type,p_amount_egp,'approved',left(coalesce(p_description,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-wallet-entry:'||v_id::text,'finance',
  'تم تحديث محفظتك','أضافت إدارة معارف حركة مالية جديدة إلى محفظتك.','courier.html',
  jsonb_build_object('entry_id',v_id,'entry_type',p_entry_type,'amount_egp',p_amount_egp));
 return v_id;
end;
$function$


-- Function: public.admin_review_platform_courier(p_user_id uuid, p_decision text, p_note text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_review_platform_courier(p_user_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','suspended') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_profiles set approval_status=p_decision,reviewed_by=(select auth.uid()),
  reviewed_at=now(),review_note=coalesce(p_note,''),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'Courier profile not found'; end if;
 if p_decision<>'approved' then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=p_user_id;
 end if;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-review:'||p_decision||':'||p_user_id::text,
  'delivery',case p_decision when 'approved' then 'تم اعتماد حساب المندوب الحر' when 'suspended' then 'تم إيقاف حساب المندوب الحر' else 'لم تتم الموافقة على طلب المندوب الحر' end,
  case p_decision when 'approved' then 'يمكنك الآن تفعيل التوفر واستقبال مهام معارف.' when 'suspended' then 'تم إيقاف استقبال المهام مؤقتًا. راجع إدارة معارف.' else 'يمكنك مراجعة الإدارة لمعرفة سبب عدم الموافقة.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
end;
$function$


-- Function: public.admin_review_platform_courier_leave(p_request_id uuid, p_decision text, p_reason text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_review_platform_courier_leave(p_request_id uuid, p_decision text, p_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid;
begin
 if not public.admin_check_platform_permission('couriers.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_leave_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_reason=left(coalesce(p_reason,''),300)
 where id=p_request_id and status='pending' returning courier_user_id into v_user;
 if v_user is null then raise exception 'طلب الإجازة غير موجود أو تمت مراجعته'; end if;
 if p_decision='approved' and exists(select 1 from public.platform_courier_leave_requests l
   where l.courier_user_id=v_user and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=v_user;
 end if;
 perform private.queue_maaref_notification(v_user,'platform-courier-leave:'||p_request_id::text||':'||p_decision,
  'delivery',case p_decision when 'approved' then 'تمت الموافقة على طلب الإجازة / الإيقاف' else 'تم رفض طلب الإجازة / الإيقاف' end,
  case p_decision when 'approved' then 'تم اعتماد طلبك. لن تستقبل مهام خلال الفترة المعتمدة.' else 'راجع إدارة معارف لمعرفة تفاصيل القرار.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
end;
$function$


-- Function: public.admin_review_platform_courier_payout(p_payout_id uuid, p_decision text, p_note text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.admin_review_platform_courier_payout(p_payout_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid;v_amount numeric(12,2);v_status text;
begin
 if not public.admin_check_platform_permission('finance.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','paid') then raise exception 'Invalid decision'; end if;
 select courier_user_id,amount_egp,status into v_user,v_amount,v_status from public.platform_courier_payout_requests where id=p_payout_id for update;
 if v_user is null then raise exception 'طلب السحب غير موجود'; end if;
 if (p_decision in ('approved','rejected') and v_status<>'pending') or (p_decision='paid' and v_status<>'approved') then
  raise exception 'حالة طلب السحب لا تسمح بهذا القرار';
 end if;
 update public.platform_courier_payout_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_note=left(coalesce(p_note,''),300),paid_at=case when p_decision='paid' then now() else paid_at end
 where id=p_payout_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-status:'||p_payout_id::text||':'||p_decision,
  'finance',case p_decision when 'approved' then 'تمت الموافقة على طلب السحب' when 'rejected' then 'تم رفض طلب السحب' else 'تم تسجيل صرف مستحقاتك' end,
  case p_decision when 'approved' then 'تم اعتماد طلب السحب، وسيتم تحديث حالته بعد الصرف.' when 'rejected' then 'راجع إدارة معارف لمعرفة سبب الرفض.' else 'تم تسجيل صرف مبلغ السحب في حسابك.' end,
  'courier.html',jsonb_build_object('payout_request_id',p_payout_id,'amount_egp',v_amount));
 return jsonb_build_object('status',p_decision,'amount_egp',v_amount);
end;
$function$


-- Function: public.confirm_platform_delivery_pickup_location(p_assignment_id uuid, p_latitude double precision, p_longitude double precision, p_accuracy_m double precision)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.confirm_platform_delivery_pickup_location(p_assignment_id uuid, p_latitude double precision, p_longitude double precision, p_accuracy_m double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_assignment public.platform_delivery_assignments%rowtype;
  v_pickup_lat double precision;
  v_pickup_lng double precision;
  v_pickup_address text;
  v_distance_m double precision;
begin
  if (select auth.uid()) is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'موقع GPS غير صالح';
  end if;
  if p_accuracy_m is null or p_accuracy_m < 0 or p_accuracy_m > 100 then
    raise exception 'دقة GPS ضعيفة؛ أعد تحديد موقعك بدقة 100 متر أو أفضل';
  end if;

  select * into v_assignment
  from public.platform_delivery_assignments
  where id=p_assignment_id for update;

  if v_assignment.id is null or v_assignment.courier_user_id is distinct from (select auth.uid()) then
    raise exception 'هذه المهمة غير مسندة إليك' using errcode='42501';
  end if;
  if v_assignment.status <> 'heading_to_pickup' then
    raise exception 'تأكيد الاستلام متاح فقط أثناء التوجه لنقطة الاستلام';
  end if;

  select d.pickup_latitude,d.pickup_longitude,d.pickup_address
    into v_pickup_lat,v_pickup_lng,v_pickup_address
  from public.delivery_route_details d
  where d.delivery_request_id=v_assignment.delivery_request_id;

  if v_pickup_lat is null or v_pickup_lng is null then
    select p.pickup_latitude,p.pickup_longitude,p.pickup_address
      into v_pickup_lat,v_pickup_lng,v_pickup_address
    from public.delivery_request_pickup_locations p
    where p.delivery_request_id=v_assignment.delivery_request_id;
  end if;
  if v_pickup_lat is null or v_pickup_lng is null then
    raise exception 'موقع الاستلام غير مسجل؛ لا يمكن تأكيد استلام الطلب';
  end if;

  v_distance_m := 2 * 6371000 * asin(sqrt(least(1,greatest(0,
    power(sin(radians(p_latitude-v_pickup_lat)/2),2)
    + cos(radians(v_pickup_lat))*cos(radians(p_latitude))
      * power(sin(radians(p_longitude-v_pickup_lng)/2),2)
  ))));
  if v_distance_m > 150 then
    raise exception 'أنت خارج نطاق نقطة الاستلام. المسافة التقريبية % متر؛ يجب الاقتراب إلى 150 متر أو أقل',
      round(v_distance_m)::integer;
  end if;

  update public.platform_delivery_assignments
  set status='picked_up',picked_up_at=now(),updated_at=now()
  where id=p_assignment_id;

  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(
    p_assignment_id,(select auth.uid()),'picked_up',
    jsonb_build_object(
      'pickup_verified_by_gps',true,
      'courier_latitude',p_latitude,'courier_longitude',p_longitude,
      'gps_accuracy_m',p_accuracy_m,'pickup_latitude',v_pickup_lat,
      'pickup_longitude',v_pickup_lng,
      'distance_to_pickup_m',round(v_distance_m)::integer,
      'pickup_address',v_pickup_address,'verified_at',now()
    )
  );

  return jsonb_build_object('status','picked_up',
    'distance_to_pickup_m',round(v_distance_m)::integer,'pickup_verified',true);
end;
$function$


-- Function: public.create_platform_courier_leave_request(p_request_type text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_reason text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.create_platform_courier_leave_request(p_request_type text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_reason text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'حساب المندوب غير معتمد';
 end if;
 if p_request_type not in ('planned_leave','emergency_leave','temporary_pause') or p_starts_at is null or p_ends_at<=p_starts_at then
  raise exception 'بيانات الإجازة أو الإيقاف غير صحيحة';
 end if;
 insert into public.platform_courier_leave_requests(courier_user_id,request_type,starts_at,ends_at,reason)
 values(v_user,p_request_type,p_starts_at,p_ends_at,left(coalesce(p_reason,''),300)) returning id into v_id;
 return v_id;
end;
$function$


-- Function: public.dispatch_next_platform_courier(p_delivery_request_id uuid)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.dispatch_next_platform_courier(p_delivery_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_req public.service_requests%rowtype; v_assignment public.platform_delivery_assignments%rowtype;
 v_current_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next uuid; v_next_no integer; v_pick_lat double precision; v_pick_lng double precision;
 v_target_city text;
begin
 select * into v_req from public.service_requests where id=p_delivery_request_id for update;
 if v_req.id is null or v_req.request_type<>'delivery' or v_req.status not in ('open','in_progress') then return jsonb_build_object('state','not_eligible'); end if;
 if exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.organizations org where org.id=v_req.organization_id and org.account_type='restaurant') then return jsonb_build_object('state','restaurant_lane'); end if;
 if not exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id
   and rd.pickup_latitude is not null and rd.pickup_longitude is not null and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null) then return jsonb_build_object('state','route_missing'); end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then return jsonb_build_object('state','company_assignment_active'); end if;
 if not (v_req.delivery_priority='urgent' or v_req.created_at<=now()-interval '30 minutes') then return jsonb_build_object('state','not_due'); end if;
 select * into v_assignment from public.platform_delivery_assignments where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
  return jsonb_build_object('state','platform_assignment_active','assignment_status',v_assignment.status);
 end if;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_current_attempt from public.platform_delivery_dispatch_attempts where assignment_id=v_assignment.id and outcome='offered' order by attempt_number desc limit 1 for update;
  if v_current_attempt.id is not null and v_current_attempt.expires_at>now() then return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_current_attempt.expires_at-now())))::int); end if;
  if v_current_attempt.id is not null then
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_current_attempt.id;
   insert into public.platform_delivery_events(assignment_id,event_type,details) values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id));
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select rd.pickup_latitude,rd.pickup_longitude into v_pick_lat,v_pick_lng from public.delivery_route_details rd where rd.delivery_request_id=v_req.id;
 v_target_city:=nullif(trim(coalesce(v_req.city,'')),'');
 if v_target_city is null then return jsonb_build_object('state','request_city_missing'); end if;
 select p.user_id into v_next
 from public.platform_courier_profiles p
 join public.platform_courier_presence pr on pr.user_id=p.user_id
 left join lateral (
  select count(*) filter(where x.outcome='accepted') as accepted_count,
         count(*) filter(where x.outcome in ('accepted','rejected','no_response')) as decision_count,
         count(*) filter(where x.outcome='no_response') as missed_count
  from public.platform_delivery_dispatch_attempts x
  where x.courier_user_id=p.user_id and x.offered_at>now()-interval '30 days'
 ) hist on true
 where p.approval_status='approved' and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
  and pr.is_available=true and pr.location_permission='granted'
  and pr.last_seen_at>now()-interval '3 minutes' and pr.current_latitude is not null and pr.current_longitude is not null
  and public.is_platform_courier_scheduled_now(p.user_id)
  and not exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=p.user_id and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and exists(select 1 from unnest(p.service_areas) area where
    private.normalize_maaref_city(area)=private.normalize_maaref_city(v_target_city)
    or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(v_target_city)||'%'
    or private.normalize_maaref_city(v_target_city) like '%'||private.normalize_maaref_city(area)||'%')
  and (
   not exists(select 1 from public.courier_zone_group_members zm join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform')
   or exists(select 1 from public.courier_zone_group_members zm
    join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    join public.courier_operating_zones zz on zz.group_id=zg.id and zz.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform'
     and private.point_in_courier_polygon(v_pick_lat,v_pick_lng,zz.polygon_coordinates))
  )
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and not exists(select 1 from public.platform_delivery_assignments pending where pending.courier_user_id=p.user_id and pending.status='offered')
  and (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by
  (0.60*sqrt(power((pr.current_latitude-v_pick_lat)*111.0,2)+power((pr.current_longitude-v_pick_lng)*111.0*cos(radians(v_pick_lat)),2)))
  +(5.0*(1.0-coalesce(hist.accepted_count::numeric/nullif(hist.decision_count,0),0.75)))
  +(4.0*coalesce(hist.missed_count::numeric/nullif(hist.decision_count,0),0))
  +(2.0*(select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))),
  pr.last_seen_at desc
 limit 1 for update of p skip locked;
 if v_next is null then
  if v_assignment.id is not null and v_assignment.status in ('declined','failed') then update public.service_requests set status='open',updated_at=now() where id=v_req.id and status='in_progress'; end if;
  return jsonb_build_object('state','no_available_courier');
 end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at) values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now() where id=v_assignment.id returning * into v_assignment;
 end if;
 update public.offers set status='withdrawn',updated_at=now() where request_id=v_req.id and status in ('submitted','accepted');
 -- Request stays open while the courier offer is pending; acceptance starts it.
 select coalesce(max(attempt_number),0)+1 into v_next_no from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number) values(v_req.id,v_assignment.id,v_next,v_next_no);
 insert into public.platform_delivery_events(assignment_id,event_type,details) values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'platform-courier-offer:'||v_assignment.id::text||':'||v_next_no::text,'delivery','مهمة توصيل جديدة من معارف',
  left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية للقبول أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_next_no,'response_seconds',45));
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45);
end;
$function$


-- Function: public.get_my_platform_courier_profile()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.get_my_platform_courier_profile()
 RETURNS TABLE(display_name text, phone text, vehicle_type text, service_areas text[], approval_status text, is_available boolean, current_city text, last_seen_at timestamp with time zone, location_permission text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,coalesce(pr.location_permission,'unknown')
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.user_id=(select auth.uid());
$function$


-- Function: public.get_my_platform_courier_wallet_summary()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.get_my_platform_courier_wallet_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_credit numeric(12,2);v_debit numeric(12,2);v_pending numeric(12,2);v_reserved numeric(12,2);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select coalesce(sum(case when entry_type in ('earning','bonus','adjustment') and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when entry_type='deduction' and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger where courier_user_id=v_user;
 select coalesce(sum(amount_egp),0) into v_reserved from public.platform_courier_payout_requests
 where courier_user_id=v_user and status in ('pending','approved','paid');
 return jsonb_build_object('posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,'available_balance',greatest(0,v_credit-v_debit-v_reserved));
end;
$function$


-- Function: public.get_platform_courier_response_score()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.get_platform_courier_response_score()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid()); v_row public.platform_courier_response_metrics%rowtype;
begin
 if v_user is null or not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user) then
  raise exception 'Platform courier account required' using errcode='42501';
 end if;
 select * into v_row from public.platform_courier_response_metrics where user_id=v_user;
 return jsonb_build_object('response_score',coalesce(v_row.response_score,100),
  'missed_offers',coalesce(v_row.missed_offers,0),
  'late_seconds_total',coalesce(v_row.late_seconds_total,0),
  'updated_at',v_row.updated_at);
end;
$function$


-- Function: public.get_platform_courier_route(p_delivery_request_id uuid)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.get_platform_courier_route(p_delivery_request_id uuid)
 RETURNS TABLE(pickup_address text, pickup_latitude double precision, pickup_longitude double precision, dropoff_address text, dropoff_latitude double precision, dropoff_longitude double precision, destination_visible boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_status text;
begin
 select a.status into v_status from public.platform_delivery_assignments a
 where a.delivery_request_id=p_delivery_request_id and a.courier_user_id=(select auth.uid());
 if v_status is null then raise exception 'لا تملك صلاحية عرض مسار هذا الطلب' using errcode='42501'; end if;
 return query
 select coalesce(rd.pickup_address,pl.pickup_address,'نقطة الاستلام'),
  coalesce(rd.pickup_latitude,pl.pickup_latitude),coalesce(rd.pickup_longitude,pl.pickup_longitude),
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_address,h.dropoff_address) else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_latitude,h.dropoff_latitude) else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_longitude,h.dropoff_longitude) else null end,
  v_status in ('picked_up','heading_to_customer','delivered')
 from public.service_requests r
 left join public.delivery_route_details rd on rd.delivery_request_id=r.id
 left join public.delivery_request_pickup_locations pl on pl.delivery_request_id=r.id
 left join public.delivery_handoff_details h on h.request_id=r.id
 where r.id=p_delivery_request_id;
end;
$function$


-- Function: public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is not null
     and auth.uid() <> p_courier_user_id
     and not public.admin_check_platform_permission('delivery.manage') then
    raise exception 'Platform courier schedule access denied' using errcode='42501';
  end if;

  return (
    with local_now as (select now() at time zone 'Africa/Cairo' as ts)
    select
      exists(
        select 1 from public.platform_courier_profiles p
        where p.user_id=p_courier_user_id and p.approval_status='approved'
      )
      and not exists(
        select 1 from public.courier_shift_requests s,local_now n
        where s.requester_user_id=p_courier_user_id and s.courier_source='platform'
          and s.request_type='swap_shift' and s.status='approved'
          and s.starts_at<=now() and s.ends_at>now()
      )
      and (
        exists(
          select 1 from public.platform_courier_profiles p
          join public.platform_courier_operating_hours h on h.user_id=p.user_id,local_now n
          where p.user_id=p_courier_user_id and p.approval_status='approved' and not h.is_off and (
            (h.weekday=extract(dow from n.ts)::smallint and (
              (h.opens_at<=h.closes_at and n.ts::time>=h.opens_at and n.ts::time<h.closes_at)
              or (h.opens_at>h.closes_at and n.ts::time>=h.opens_at)
            ))
            or (h.weekday=((extract(dow from n.ts)::integer+6)%7)::smallint and h.opens_at>h.closes_at and n.ts::time<h.closes_at)
          )
        )
        or exists(
          select 1 from public.courier_shift_requests s,local_now n
          where s.courier_source='platform' and s.status='approved' and s.starts_at<=now() and s.ends_at>now()
            and ((s.request_type='extra_shift' and s.requester_user_id=p_courier_user_id)
              or (s.request_type='swap_shift' and s.counterpart_user_id=p_courier_user_id))
        )
      )
      and not exists(
        select 1 from public.platform_courier_leave_requests l
        where l.courier_user_id=p_courier_user_id and l.status='approved'
          and l.starts_at<=now() and l.ends_at>now()
      )
  );
end;
$function$


-- Function: public.list_my_platform_courier_hours()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_my_platform_courier_hours()
 RETURNS TABLE(weekday smallint, opens_at time without time zone, closes_at time without time zone, is_off boolean, timezone text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select h.weekday,h.opens_at,h.closes_at,h.is_off,h.timezone
 from public.platform_courier_operating_hours h where h.user_id=(select auth.uid()) order by h.weekday;
$function$


-- Function: public.list_my_platform_courier_leave_requests()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_my_platform_courier_leave_requests()
 RETURNS TABLE(id uuid, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, reason text, status text, review_reason text, created_at timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select l.id,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.review_reason,l.created_at
 from public.platform_courier_leave_requests l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$function$


-- Function: public.list_my_platform_courier_payouts()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_my_platform_courier_payouts()
 RETURNS TABLE(id uuid, amount_egp numeric, note text, status text, review_note text, created_at timestamp with time zone, paid_at timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select p.id,p.amount_egp,p.note,p.status,p.review_note,p.created_at,p.paid_at
 from public.platform_courier_payout_requests p where p.courier_user_id=(select auth.uid())
 order by p.created_at desc limit 50;
$function$


-- Function: public.list_my_platform_courier_wallet_entries()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_my_platform_courier_wallet_entries()
 RETURNS TABLE(id uuid, entry_type text, amount_egp numeric, status text, description text, created_at timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select l.id,l.entry_type,l.amount_egp,l.status,l.description,l.created_at
 from public.platform_courier_wallet_ledger l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$function$


-- Function: public.list_my_platform_delivery_tasks()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_my_platform_delivery_tasks()
 RETURNS TABLE(assignment_id uuid, delivery_request_id uuid, request_title text, request_details text, request_city text, delivery_priority text, assignment_status text, offered_at timestamp with time zone, attempt_expires_at timestamp with time zone, attempt_number integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select a.id,a.delivery_request_id,r.title,r.details,r.city,r.delivery_priority,
  a.status,a.offered_at,d.expires_at,d.attempt_number
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 left join lateral (
  select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id and x.courier_user_id=(select auth.uid())
  order by x.attempt_number desc limit 1
 ) d on true
 where a.courier_user_id=(select auth.uid())
   and (a.status<>'offered' or d.expires_at>now())
 order by a.offered_at desc limit 50;
$function$


-- Function: public.list_pending_platform_delivery_fees()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_pending_platform_delivery_fees()
 RETURNS TABLE(delivery_request_id uuid, organization_id uuid, company_name text, amount_egp numeric, status text, description text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('finance.read') then
  raise exception 'Maaref platform administrator access required' using errcode='42501';
 end if;
 return query select l.delivery_request_id,l.organization_id,o.name,
  l.amount_egp,l.status,l.description,l.created_at
 from public.delivery_finance_ledger l
 join public.organizations o on o.id=l.organization_id
 where l.party_type='platform' and l.status in ('pending_review','disputed')
 order by l.created_at desc limit 500;
end;
$function$


-- Function: public.list_platform_delivery_fees()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.list_platform_delivery_fees()
 RETURNS SETOF delivery_company_ledger
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('finance.read') then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select * from public.delivery_company_ledger
 where status in ('pending_review','disputed') order by created_at asc limit 500;
end;
$function$


-- Function: public.process_platform_free_courier_dispatches()
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.process_platform_free_courier_dispatches()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v record; v_count integer:=0;
begin
 if current_setting('request.jwt.claim.role',true) is distinct from 'service_role'
    and current_user not in ('postgres','supabase_admin') then raise exception 'Service role required' using errcode='42501'; end if;
 for v in
  select r.id from public.service_requests r
  where r.request_type='delivery' and r.status in ('open','in_progress')
   and (r.delivery_priority='urgent' or r.created_at<=now()-interval '30 minutes'
    or exists(select 1 from public.platform_delivery_assignments pa join public.platform_delivery_dispatch_attempts da on da.assignment_id=pa.id
      where pa.delivery_request_id=r.id and pa.status='offered' and da.outcome='offered' and da.expires_at<=now()))
   and exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=r.id
     and rd.pickup_latitude is not null and rd.pickup_longitude is not null and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null)
   and not exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.organizations org where org.id=r.organization_id and org.account_type='restaurant')
   and not exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=r.id
      and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
   and not exists(select 1 from public.platform_delivery_assignments a where a.delivery_request_id=r.id
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
  order by case when r.delivery_priority='urgent' then 0 else 1 end,r.created_at
  limit 100 for update of r skip locked
 loop
  perform public.dispatch_next_platform_courier(v.id);
  v_count:=v_count+1;
 end loop;
 return v_count;
end;
$function$


-- Function: public.register_platform_courier(p_display_name text, p_phone text, p_vehicle_type text, p_service_areas text[])
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.register_platform_courier(p_display_name text, p_phone text, p_vehicle_type text, p_service_areas text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_status text;v_areas text[];
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(trim(coalesce(p_display_name,'')))<3 then raise exception 'الاسم بالكامل مطلوب'; end if;
 if length(trim(coalesce(p_phone,'')))<7 then raise exception 'رقم هاتف صحيح مطلوب'; end if;
 if exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
  where m.user_id=v_user and o.account_type='delivery_company' and m.member_role in ('owner','staff')) then
  raise exception 'هذا الحساب مرتبط حاليًا بشركة توصيل. استخدم حسابًا مستقلًا لفريق معارف الحر.';
 end if;
 select array_agg(distinct trim(x)) into v_areas
 from unnest(coalesce(p_service_areas,'{}'::text[])) x
 where length(trim(x))>=2;
 if coalesce(cardinality(v_areas),0)=0 then raise exception 'حدد منطقة عمل واحدة على الأقل حتى نرشح لك الطلبات القريبة'; end if;
 if cardinality(v_areas)>20 then raise exception 'يمكن تحديد 20 منطقة عمل كحد أقصى'; end if;
 insert into public.platform_courier_profiles(user_id,display_name,phone,vehicle_type,service_areas)
 values(v_user,trim(p_display_name),trim(p_phone),coalesce(nullif(trim(p_vehicle_type),''),'غير محدد'),v_areas)
 on conflict(user_id) do update set display_name=excluded.display_name,phone=excluded.phone,
  vehicle_type=excluded.vehicle_type,service_areas=excluded.service_areas,updated_at=now()
 where public.platform_courier_profiles.approval_status in ('pending','rejected');
 select approval_status into v_status from public.platform_courier_profiles where user_id=v_user;
 return jsonb_build_object('status',v_status,'message',case when v_status='approved' then 'حسابك معتمد بالفعل' else 'تم استلام طلب تسجيلك كمندوب حر للمراجعة' end);
end;
$function$


-- Function: public.request_platform_courier_payout(p_amount_egp numeric, p_note text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.request_platform_courier_payout(p_amount_egp numeric, p_note text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_wallet jsonb;v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 perform 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved' for update;
 if not found then raise exception 'حساب المندوب الحر غير معتمد'; end if;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'أدخل مبلغ سحب صحيح'; end if;
 v_wallet:=public.get_my_platform_courier_wallet_summary();
 if p_amount_egp>(v_wallet->>'available_balance')::numeric then raise exception 'الرصيد المتاح لا يكفي لهذا السحب'; end if;
 insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,note)
 values(v_user,p_amount_egp,left(coalesce(p_note,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-request:'||v_id::text,'finance',
  'تم استلام طلب سحبك','تم إرسال طلب السحب إلى إدارة معارف للمراجعة.','courier.html',
  jsonb_build_object('payout_request_id',v_id,'amount_egp',p_amount_egp));
 return v_id;
end;
$function$


-- Function: public.respond_to_platform_delivery_offer(p_assignment_id uuid, p_decision text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.respond_to_platform_delivery_offer(p_assignment_id uuid, p_decision text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype; v_d public.platform_delivery_dispatch_attempts%rowtype; v_elapsed_seconds numeric:=0; v_next_dispatch jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_decision not in ('accepted','declined') then raise exception 'Invalid decision'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if v_a.status<>'offered' then return jsonb_build_object('state',v_a.status); end if;
 select * into v_d from public.platform_delivery_dispatch_attempts where assignment_id=v_a.id and courier_user_id=v_user and outcome='offered' order by attempt_number desc limit 1 for update;
 if v_d.id is null or v_d.expires_at<=now() then
  if v_d.id is not null then
   v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_d.offered_at)));
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_d.id;
   insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
   values(v_user,greatest(0,100-(v_elapsed_seconds*0.10)),1,ceil(v_elapsed_seconds)::bigint)
   on conflict(user_id) do update set
    response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
    missed_offers=public.platform_courier_response_metrics.missed_offers+1,
    late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
    updated_at=now();
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(v_a.id,v_user,'offer_expired',jsonb_build_object('response_seconds',45,'elapsed_seconds',ceil(v_elapsed_seconds),'response_score_penalty',round(v_elapsed_seconds*0.10,2)));
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
  return jsonb_build_object('state','expired','next_dispatch',v_next_dispatch);
 end if;
 if p_decision in ('accepted','declined') then
  v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_d.offered_at)));
  insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
  values(v_user,greatest(0,100-(v_elapsed_seconds*0.10)),0,ceil(v_elapsed_seconds)::bigint)
  on conflict(user_id) do update set
   response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
   late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
   updated_at=now();
 end if;
 update public.platform_delivery_dispatch_attempts set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,responded_at=now() where id=v_d.id;
 update public.platform_delivery_assignments set status=p_decision,responded_at=now(),updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details) values(v_a.id,v_user,p_decision,jsonb_build_object('attempt_number',v_d.attempt_number));
 if p_decision='accepted' then
  update public.service_requests set status='in_progress',updated_at=now() where id=v_a.delivery_request_id and status='open';
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-accepted:'||v_a.delivery_request_id::text,'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف الحر تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 else
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
 end if;
 return jsonb_build_object('state',p_decision,'next_dispatch',v_next_dispatch);
end;
$function$


-- Function: public.review_platform_delivery_fee(p_delivery_request_id uuid, p_decision text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.review_platform_delivery_fee(p_delivery_request_id uuid, p_decision text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('finance.manage') then
  raise exception 'Maaref platform administrator access required' using errcode='42501';
 end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid review decision'; end if;
 update public.delivery_finance_ledger set
  status=case when p_decision='approved' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where delivery_request_id=p_delivery_request_id and party_type='platform' and status='pending_review';
 if not found then raise exception 'No pending platform fee entry found'; end if;
end;
$function$


-- Function: public.save_my_platform_courier_hours(p_hours jsonb)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.save_my_platform_courier_hours(p_hours jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid()); v_count integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'اعتماد حساب المندوب مطلوب قبل تعديل الوردية' using errcode='42501';
 end if;
 if jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)<>7 then raise exception 'يجب إرسال جدول الأيام السبعة'; end if;
 insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
 select v_user,x.weekday,x.opens_at,x.closes_at,x.is_off,'Africa/Cairo'
 from jsonb_to_recordset(p_hours) as x(weekday smallint,opens_at time,closes_at time,is_off boolean)
 on conflict(user_id,weekday) do update set opens_at=excluded.opens_at,closes_at=excluded.closes_at,
  is_off=excluded.is_off,timezone='Africa/Cairo',updated_at=now();
 get diagnostics v_count=row_count;
 return v_count;
end;
$function$


-- Function: public.set_platform_courier_presence(p_is_available boolean, p_latitude double precision, p_longitude double precision, p_city text, p_location_permission text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=""
CREATE OR REPLACE FUNCTION public.set_platform_courier_presence(p_is_available boolean, p_latitude double precision, p_longitude double precision, p_city text, p_location_permission text DEFAULT 'granted'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_approval text; v_active_task boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select approval_status into v_approval from public.platform_courier_profiles where user_id=v_user;
 if v_approval is null then raise exception 'حساب المندوب الحر غير موجود' using errcode='42501'; end if;
 select exists(select 1 from public.platform_delivery_assignments a where a.courier_user_id=v_user
  and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')) into v_active_task;
 if p_location_permission not in ('unknown','granted','denied','disabled') then raise exception 'Invalid location permission'; end if;
 if p_is_available and (p_latitude is null or p_longitude is null or p_location_permission<>'granted') then raise exception 'يجب تفعيل الموقع ومنح الإذن قبل استقبال المهام'; end if;
 if p_is_available and v_approval<>'approved' and not v_active_task then raise exception 'حساب المندوب الحر يحتاج اعتماد الإدارة أولاً' using errcode='42501'; end if;
 if p_is_available and not public.is_platform_courier_scheduled_now(v_user) and not v_active_task then
  raise exception 'خارج ساعات العمل أو لديك إجازة معتمدة؛ لا يمكن استقبال مهام جديدة';
 end if;
 insert into public.platform_courier_presence(user_id,is_available,current_latitude,current_longitude,current_city,location_permission,last_seen_at,updated_at)
 values(v_user,p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),p_location_permission,now(),now())
 on conflict(user_id) do update set is_available=excluded.is_available,
  current_latitude=case when excluded.current_latitude is not null then excluded.current_latitude else public.platform_courier_presence.current_latitude end,
  current_longitude=case when excluded.current_longitude is not null then excluded.current_longitude else public.platform_courier_presence.current_longitude end,
  current_city=coalesce(excluded.current_city,public.platform_courier_presence.current_city),
  location_permission=excluded.location_permission,last_seen_at=now(),updated_at=now();
 return jsonb_build_object('available',p_is_available,'last_seen_at',now());
end;
$function$


-- Function: public.update_platform_delivery_status(p_assignment_id uuid, p_next_status text)
-- Owner: postgres
-- Catalog ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- Function settings: search_path=public, auth, private, pg_temp
CREATE OR REPLACE FUNCTION public.update_platform_delivery_status(p_assignment_id uuid, p_next_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'private', 'pg_temp'
AS $function$
declare
 v_user uuid:=auth.uid();
 v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments
 where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then
  raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501';
 end if;
 if p_next_status='picked_up' then
  raise exception 'يجب تأكيد الاستلام من نقطة الالتقاط عبر GPS';
 end if;
 if p_next_status='delivered' and not exists(
  select 1 from public.delivery_handoff_proofs p
  where p.assignment_source='platform' and p.assignment_id=p_assignment_id
 ) then
  raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا';
 end if;
 if not (
  (v_a.status='accepted' and p_next_status='heading_to_pickup')
  or (v_a.status='heading_to_pickup' and p_next_status='failed')
  or (v_a.status='picked_up' and p_next_status='heading_to_customer')
  or (v_a.status='heading_to_customer' and p_next_status='delivered')
  or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')
 ) then raise exception 'تسلسل حالة المهمة غير صحيح'; end if;

 update public.platform_delivery_assignments
 set status=p_next_status,
     delivered_at=case when p_next_status='delivered' then now() else delivered_at end,
     updated_at=now()
 where id=v_a.id;

 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type)
 values(v_a.id,v_user,p_next_status);

 if p_next_status='delivered' then
  update public.service_requests set status='completed',updated_at=now()
  where id=v_a.delivery_request_id and status in ('open','in_progress');
  perform private.queue_maaref_notification(
   (select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-complete:'||v_a.delivery_request_id::text,
   'delivery','تم تسليم طلب التوصيل',
   'تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id)
  );
 elsif p_next_status='failed' then
  update public.service_requests set status='open',updated_at=now()
  where id=v_a.delivery_request_id and status='in_progress';
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;

 return jsonb_build_object('state',p_next_status);
end;
$function$


-- Current triggers attached to the ten platform-courier tables:
-- platform_courier_leave_requests.audit_courier_admin_change
CREATE TRIGGER audit_courier_admin_change AFTER INSERT OR DELETE OR UPDATE ON platform_courier_leave_requests FOR EACH ROW EXECUTE FUNCTION private.audit_courier_admin_table_change();

-- platform_courier_payout_requests.audit_courier_admin_change
CREATE TRIGGER audit_courier_admin_change AFTER INSERT OR DELETE OR UPDATE ON platform_courier_payout_requests FOR EACH ROW EXECUTE FUNCTION private.audit_courier_admin_table_change();

-- platform_courier_presence.capture_free_courier_location_history
CREATE TRIGGER capture_free_courier_location_history AFTER INSERT OR UPDATE OF current_latitude, current_longitude ON platform_courier_presence FOR EACH ROW EXECUTE FUNCTION capture_admin_courier_location_history();

-- platform_courier_presence.trg_capture_platform_courier_geo_monitoring
CREATE TRIGGER trg_capture_platform_courier_geo_monitoring AFTER INSERT OR UPDATE OF is_available, current_latitude, current_longitude, last_seen_at, location_permission ON platform_courier_presence FOR EACH ROW EXECUTE FUNCTION private.capture_courier_geo_monitoring();

-- platform_courier_presence.trg_guard_platform_start_attendance
CREATE TRIGGER trg_guard_platform_start_attendance BEFORE INSERT OR UPDATE OF is_available ON platform_courier_presence FOR EACH ROW EXECUTE FUNCTION private.guard_courier_start_attendance_before_availability();

-- platform_courier_profiles.audit_courier_admin_change
CREATE TRIGGER audit_courier_admin_change AFTER INSERT OR DELETE OR UPDATE ON platform_courier_profiles FOR EACH ROW EXECUTE FUNCTION private.audit_courier_admin_table_change();

-- platform_courier_profiles.seed_platform_courier_hours_after_insert
CREATE TRIGGER seed_platform_courier_hours_after_insert AFTER INSERT ON platform_courier_profiles FOR EACH ROW EXECUTE FUNCTION private.seed_platform_courier_hours();

-- platform_courier_wallet_ledger.audit_courier_admin_change
CREATE TRIGGER audit_courier_admin_change AFTER INSERT OR DELETE OR UPDATE ON platform_courier_wallet_ledger FOR EACH ROW EXECUTE FUNCTION private.audit_courier_admin_table_change();

-- platform_delivery_assignments.trg_enforce_platform_courier_operating_zone
CREATE TRIGGER trg_enforce_platform_courier_operating_zone BEFORE INSERT OR UPDATE OF courier_user_id ON platform_delivery_assignments FOR EACH ROW EXECUTE FUNCTION private.enforce_courier_operating_zone_assignment();
