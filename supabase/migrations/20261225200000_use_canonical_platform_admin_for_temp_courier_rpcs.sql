-- Replace brittle owner-email checks with the canonical platform-owner authorization helper.
-- Definitions are copied from the tracked production RPC snapshot migration
-- 20261206140643_snapshot_missing_frontend_rpc_definitions.sql; only the authorization
-- predicate and fixed search_path are normalized. No data is changed.
CREATE OR REPLACE FUNCTION public.admin_list_temp_courier_bookings()
 RETURNS TABLE(booking_id uuid, title text, city text, area text, status text, starts_at timestamp with time zone, ends_at timestamp with time zone, requester_kind text, requester_user_id uuid, selected_courier_user_id uuid, accepted_amount_egp numeric, applications_count bigint, open_incidents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'غير مصرح: إدارة المنصة فقط' using errcode='42501'; end if;
 return query select b.id,b.title,b.city,b.area,b.status,b.starts_at,b.ends_at,b.requester_kind,b.requester_user_id,b.selected_courier_user_id,b.accepted_amount_egp,
  (select count(*) from public.maaref_temp_courier_applications a where a.booking_id=b.id),
  (select count(*) from public.maaref_temp_courier_incidents i where i.booking_id=b.id and i.status in ('open','under_review'))
 from public.maaref_temp_courier_bookings b order by b.created_at desc limit 500;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_list_temp_courier_incidents()
 RETURNS TABLE(incident_id uuid, booking_id uuid, title text, city text, area text, reported_by uuid, incident_type text, description text, incident_status text, booking_status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'غير مصرح: إدارة المنصة فقط' using errcode='42501'; end if;
 return query select i.id,i.booking_id,b.title,b.city,b.area,i.reported_by,i.incident_type,i.description,i.status,b.status,i.created_at
 from public.maaref_temp_courier_incidents i join public.maaref_temp_courier_bookings b on b.id=i.booking_id
 where i.status in ('open','under_review') order by i.created_at asc limit 300;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_resolve_temp_courier_incident(p_incident_id uuid, p_decision text, p_resolution_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i public.maaref_temp_courier_incidents%rowtype;b public.maaref_temp_courier_bookings%rowtype;v_next text;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'غير مصرح: إدارة المنصة فقط' using errcode='42501'; end if;
 if p_decision not in ('resume','complete','cancel','reject') then raise exception 'قرار المراجعة غير صالح'; end if;
 select * into i from public.maaref_temp_courier_incidents where id=p_incident_id for update;
 if not found or i.status not in ('open','under_review') then raise exception 'الاعتراض غير موجود أو تمت مراجعته'; end if;
 select * into b from public.maaref_temp_courier_bookings where id=i.booking_id for update;
 if p_decision in ('resume','reject') then v_next=coalesce(nullif(i.status_before_dispute,'disputed'),b.status);
 elsif p_decision='complete' then
  if b.checked_out_at is null then raise exception 'لا يمكن إغلاق العمل كمكتمل قبل تسجيل الانصراف النهائي'; end if;
  v_next='completed';
 else v_next='cancelled'; end if;
 update public.maaref_temp_courier_incidents set status=case when p_decision='reject' then 'rejected' else 'resolved' end,
  resolution_note=left(coalesce(p_resolution_note,''),1500),resolved_by=auth.uid(),resolved_at=now() where id=p_incident_id;
 update public.maaref_temp_courier_bookings set status=v_next,updated_at=now()
 where id=i.booking_id and status in ('disputed','active','booked','completed');
 if p_decision='cancel' then
  update public.maaref_temp_courier_settlements set status='cancelled',updated_at=now() where booking_id=i.booking_id and status in ('pending','disputed');
 elsif p_decision in ('resume','reject','complete') then
  update public.maaref_temp_courier_settlements set status='pending',updated_at=now() where booking_id=i.booking_id and status='disputed';
 end if;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(i.booking_id,auth.uid(),'admin_dispute_resolved',jsonb_build_object('incident_id',i.id,'decision',p_decision,'new_booking_status',v_next));
 perform private.queue_maaref_notification(b.requester_user_id,'temp_dispute_resolved:'||i.id::text,'courier_booking','تمت مراجعة اعتراض الحجز',
  'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),'/customer.html#temp-bookings',jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision));
 if b.selected_courier_user_id is not null then
  perform private.queue_maaref_notification(b.selected_courier_user_id,'temp_dispute_resolved:'||i.id::text,'courier_booking','تمت مراجعة اعتراض الحجز',
   'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),'/courier.html#temp-bookings',jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision));
 end if;
 return jsonb_build_object('status','resolved','booking_status',v_next);
end $function$;
REVOKE ALL ON FUNCTION public.admin_list_temp_courier_bookings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_bookings() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_list_temp_courier_incidents() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_incidents() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) TO authenticated, service_role;
