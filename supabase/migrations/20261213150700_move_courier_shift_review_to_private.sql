-- Move courier shift review implementation out of the exposed public schema.
create or replace function private.admin_review_courier_shift_request(p_request_id uuid, p_decision text, p_note text default ''::text)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_user uuid;v_counterpart uuid;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.manage') then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'قرار الوردية غير صالح'; end if;
 select requester_user_id,counterpart_user_id into v_user,v_counterpart from public.courier_shift_requests where id=p_request_id and status='pending_admin' for update;
 if v_user is null then raise exception 'طلب الوردية غير موجود أو لم يكتمل مسار الموافقة'; end if;
 update public.courier_shift_requests set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),review_note=left(trim(coalesce(p_note,'')),1000),updated_at=now() where id=p_request_id;
 perform private.queue_maaref_notification(v_user,'courier_shift_decision:'||p_request_id::text,'courier_shift',
  case when p_decision='approved' then 'تمت الموافقة على طلب الوردية' else 'تم رفض طلب الوردية' end,
  coalesce(nullif(trim(p_note),''),'تم تحديث حالة طلب الوردية.'),'courier.html',jsonb_build_object('shift_request_id',p_request_id,'status',p_decision));
 if v_counterpart is not null then
  perform private.queue_maaref_notification(v_counterpart,'courier_shift_decision_other:'||p_request_id::text,'courier_shift',
   'تحديث طلب تبديل الوردية','تم تحديث حالة طلب تبديل الوردية.','courier.html',jsonb_build_object('shift_request_id',p_request_id,'status',p_decision));
 end if;
 return true;
end; $function$;
revoke all on function private.admin_review_courier_shift_request(uuid,text,text) from public, anon;
grant execute on function private.admin_review_courier_shift_request(uuid,text,text) to authenticated;

create or replace function public.admin_review_courier_shift_request(p_request_id uuid, p_decision text, p_note text default ''::text)
returns boolean language sql security invoker set search_path to ''
as $function$ select private.admin_review_courier_shift_request(p_request_id,p_decision,p_note); $function$;
revoke all on function public.admin_review_courier_shift_request(uuid,text,text) from public, anon;
grant execute on function public.admin_review_courier_shift_request(uuid,text,text) to authenticated;
