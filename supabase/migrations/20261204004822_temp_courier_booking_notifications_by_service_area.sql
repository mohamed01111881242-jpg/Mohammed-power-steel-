
create or replace function public.create_temp_courier_booking(
 p_organization_id uuid,p_title text,p_work_description text,p_city text,p_area text,p_work_address text,
 p_starts_at timestamptz,p_ends_at timestamptz,p_work_days integer,p_hours_per_day numeric,
 p_pay_model text,p_offered_amount_egp numeric,p_expected_tasks text,p_equipment_notes text,
 p_contact_name text,p_contact_phone text
) returns uuid language plpgsql security definer set search_path=public,auth,private,pg_temp as $$
declare v_id uuid;v_kind text;v_user uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if coalesce(trim(p_title),'')='' or coalesce(trim(p_work_description),'')='' or coalesce(trim(p_city),'')='' or coalesce(trim(p_area),'')='' then raise exception 'أكمل عنوان العمل والوصف والمنطقة'; end if;
 if coalesce(trim(p_contact_name),'')='' or coalesce(trim(p_contact_phone),'')='' then raise exception 'أدخل اسم المسؤول ورقم التواصل'; end if;
 if p_starts_at<now() or p_starts_at>now()+interval '90 days' or p_ends_at<=p_starts_at or p_ends_at>now()+interval '120 days' then raise exception 'موعد العمل غير صالح'; end if;
 if p_work_days not between 1 and 30 or p_hours_per_day not between 1 and 16 then raise exception 'مدة العمل أو عدد الساعات غير صالح'; end if;
 if p_pay_model not in ('fixed_hour','fixed_day','fixed_total','negotiable') or coalesce(p_offered_amount_egp,0)<0 then raise exception 'طريقة الأجر غير صالحة'; end if;
 if p_organization_id is null then v_kind:='individual';
 else
  if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) then raise exception 'لا تملك صلاحية الحجز لهذا النشاط'; end if;
  v_kind:='organization';
 end if;
 insert into public.maaref_temp_courier_bookings(requester_user_id,requester_organization_id,requester_kind,title,work_description,city,area,work_address,starts_at,ends_at,work_days,hours_per_day,pay_model,offered_amount_egp,expected_tasks,equipment_notes,requester_contact_name,requester_contact_phone)
 values(auth.uid(),p_organization_id,v_kind,trim(p_title),trim(p_work_description),trim(p_city),trim(p_area),nullif(trim(p_work_address),''),p_starts_at,p_ends_at,p_work_days,p_hours_per_day,p_pay_model,p_offered_amount_egp,nullif(trim(p_expected_tasks),''),nullif(trim(p_equipment_notes),''),trim(p_contact_name),trim(p_contact_phone))
 returning id into v_id;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_id,auth.uid(),'booking_created',jsonb_build_object('requester_kind',v_kind,'days',p_work_days,'hours_per_day',p_hours_per_day,'pay_model',p_pay_model));
 for v_user in
  select distinct candidate.user_id from (
   select p.user_id,p.service_areas from public.platform_courier_profiles p where p.approval_status='approved'
   union
   select m.user_id,cp.service_areas from public.memberships m
    join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
    join public.organizations o on o.id=m.organization_id
   where m.member_role='staff' and o.account_type='delivery_company' and cp.company_status='active'
  ) candidate
  where candidate.user_id<>auth.uid() and coalesce(cardinality(candidate.service_areas),0)>0
   and exists(select 1 from unnest(candidate.service_areas) ar(value) where
    lower(trim(ar.value)) in ('all','الكل','كل المناطق') or lower(trim(ar.value))=lower(trim(p_city))
    or lower(trim(ar.value))=lower(trim(p_area)) or lower(trim(ar.value))=lower(trim(p_city||' - '||p_area))
    or lower(trim(p_city)) like '%'||lower(trim(ar.value))||'%' or lower(trim(p_area)) like '%'||lower(trim(ar.value))||'%'
    or lower(trim(ar.value)) like '%'||lower(trim(p_city))||'%')
 loop
  perform private.queue_maaref_notification(v_user,'temp_booking:'||v_id::text,'courier_booking','فرصة عمل مؤقتة جديدة',
   'يوجد حجز مندوب مؤقت جديد في '||trim(p_city)||' - '||trim(p_area)||'. افتح معارف للاطلاع والتقديم.',
   '/courier.html#temp-bookings',jsonb_build_object('booking_id',v_id,'city',p_city,'area',p_area,'work_days',p_work_days));
 end loop;
 return v_id;
end $$;
revoke all on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) from public,anon;
grant execute on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) to authenticated;
