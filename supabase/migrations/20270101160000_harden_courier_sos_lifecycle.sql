-- Prevent reopening resolved courier SOS alerts and notify the reporting courier.
-- Persist SOS reports even if the notification queue is temporarily unavailable.
create or replace function public.create_courier_sos_alert(
 p_source text,p_organization_id uuid,p_latitude double precision,p_longitude double precision,p_details text default ''
)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_alert uuid;
 v_org uuid;
 v_admin uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source not in ('company','platform') then raise exception 'نوع المندوب غير صالح'; end if;
 if p_latitude is null or p_longitude is null
  or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  raise exception 'تعذر تحديد موقعك؛ فعّل GPS وحاول مرة أخرى';
 end if;

 if p_source='company' then
  select m.organization_id into v_org
  from public.memberships m
  join public.organizations o on o.id=m.organization_id
  where m.user_id=auth.uid() and m.organization_id=p_organization_id
   and o.account_type='delivery_company'
  limit 1;
  if v_org is null then
   raise exception 'لا توجد عضوية شركة توصيل صالحة' using errcode='42501';
  end if;
 else
  if not exists(
   select 1 from public.platform_courier_profiles p
   where p.user_id=auth.uid() and p.approval_status='approved'
  ) then
   raise exception 'حساب المندوب الحر غير معتمد' using errcode='42501';
  end if;
 end if;

 insert into public.courier_sos_alerts(
  courier_user_id,courier_source,organization_id,latitude,longitude,details
 ) values(
  auth.uid(),p_source,v_org,p_latitude,p_longitude,left(coalesce(p_details,''),1000)
 ) returning id into v_alert;

 begin
  for v_admin in select user_id from public.platform_admins loop
   begin
    perform private.queue_maaref_notification(
     v_admin,'courier_sos:'||v_alert::text||':'||v_admin::text,
     'courier_sos','تنبيه طوارئ من مندوب معارف',
     'تم إرسال تنبيه طوارئ من مندوب. افتح لوحة إدارة المناديب لمراجعة الموقع والتفاصيل.',
     'admin.html#couriers',jsonb_build_object('alert_id',v_alert,'courier_user_id',auth.uid())
    );
   exception when others then
    raise warning 'Courier SOS notification enqueue failed for admin % and alert %: %',v_admin,v_alert,sqlerrm;
   end;
  end loop;
 exception when others then
  raise warning 'Courier SOS alert % persisted but admin notification scan failed: %',v_alert,sqlerrm;
 end;
 return v_alert;
end;
$$;
revoke all on function public.create_courier_sos_alert(text,uuid,double precision,double precision,text) from public,anon;
grant execute on function public.create_courier_sos_alert(text,uuid,double precision,double precision,text) to authenticated;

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
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 if p_status not in ('acknowledged','resolved','false_alarm') then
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
 begin
  perform private.queue_maaref_notification(
   v_alert.courier_user_id,
   'courier_sos_status:'||p_alert_id::text||':'||p_status,
   'courier_sos',v_title,v_body,'courier.html',
   jsonb_build_object('alert_id',p_alert_id,'status',p_status,'resolution_note',left(trim(coalesce(p_note,'')),1000))
  );
 exception when others then
  raise warning 'Courier SOS status changed for alert % but courier notification enqueue failed: %',p_alert_id,sqlerrm;
 end;
 return true;
end;
$$;

revoke all on function public.admin_resolve_courier_sos_alert(uuid,text,text) from public,anon;
grant execute on function public.admin_resolve_courier_sos_alert(uuid,text,text) to authenticated;
