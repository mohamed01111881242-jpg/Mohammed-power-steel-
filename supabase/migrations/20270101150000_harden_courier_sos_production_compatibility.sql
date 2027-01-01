-- Forward-only SOS lifecycle hardening compatible with the hosted production permission/audit model.
-- Preserve the existing safety.manage authorization and platform audit trail.
create or replace function public.admin_resolve_courier_sos_alert(
 p_alert_id uuid,p_status text,p_note text default ''
)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare
 v_alert public.courier_sos_alerts%rowtype;
 v_title text;
 v_body text;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('safety.manage') then
  raise exception 'صلاحية إدارة تنبيهات السلامة مطلوبة' using errcode='42501';
 end if;
 if p_status is null or p_status not in ('acknowledged','resolved','false_alarm') then
  raise exception 'حالة التنبيه غير صالحة' using errcode='22023';
 end if;
 if length(coalesce(p_note,''))>1000 then
  raise exception 'ملاحظة معالجة التنبيه أطول من المسموح' using errcode='22023';
 end if;

 select * into v_alert
 from public.courier_sos_alerts
 where id=p_alert_id
 for update;
 if not found then raise exception 'تنبيه الطوارئ غير موجود'; end if;

 -- Terminal states are immutable; exact retries are idempotent.
 if v_alert.status in ('resolved','false_alarm') then
  if v_alert.status=p_status then return true; end if;
  raise exception 'لا يمكن إعادة فتح تنبيه طوارئ تم إغلاقه' using errcode='55000';
 end if;
 if v_alert.status='acknowledged' and p_status='acknowledged' then
  return true;
 end if;

 update public.courier_sos_alerts
 set status=p_status,
  acknowledged_by=coalesce(acknowledged_by,auth.uid()),
  acknowledged_at=coalesce(acknowledged_at,now()),
  resolution_note=left(trim(coalesce(p_note,'')),1000),
  resolved_at=case when p_status in ('resolved','false_alarm') then now() else null end
 where id=p_alert_id;

 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'courier_sos.status_changed','courier_sos_alert',p_alert_id,
  jsonb_build_object(
   'courier_user_id',v_alert.courier_user_id,
   'before_status',v_alert.status,
   'status',p_status,
   'note',left(trim(coalesce(p_note,'')),1000)
  ));

 v_title:=case p_status
  when 'acknowledged' then 'استلمت إدارة معارف تنبيه الطوارئ'
  when 'resolved' then 'تمت معالجة تنبيه الطوارئ'
  else 'تم إغلاق تنبيه الطوارئ بعد المراجعة'
 end;
 v_body:=case p_status
  when 'acknowledged' then 'تم استلام تنبيهك وبدأت الإدارة مراجعته. إذا كان الخطر مستمرًا فاتصل بالطوارئ المحلية مباشرة.'
  when 'resolved' then 'سجلت إدارة معارف معالجة التنبيه. ملاحظة الإدارة: '||coalesce(nullif(trim(p_note),''),'لا توجد ملاحظة إضافية.')
  else 'راجعت الإدارة التنبيه وسجلته كإنذار غير صحيح. ملاحظة الإدارة: '||coalesce(nullif(trim(p_note),''),'لا توجد ملاحظة إضافية.')
 end;
 perform private.queue_maaref_notification(
  v_alert.courier_user_id,
  'courier_sos_status:'||p_alert_id::text||':'||p_status,
  'courier_sos',v_title,v_body,'courier.html',
  jsonb_build_object('alert_id',p_alert_id,'status',p_status,'resolution_note',left(trim(coalesce(p_note,'')),1000))
 );
 return true;
end;
$$;

revoke all on function public.admin_resolve_courier_sos_alert(uuid,text,text) from public,anon;
grant execute on function public.admin_resolve_courier_sos_alert(uuid,text,text) to authenticated;
