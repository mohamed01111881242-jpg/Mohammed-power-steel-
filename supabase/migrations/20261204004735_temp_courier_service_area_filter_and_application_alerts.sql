
create or replace function public.list_available_temp_courier_bookings()
returns table(booking_id uuid,title text,work_description text,city text,area text,starts_at timestamptz,ends_at timestamptz,work_days integer,hours_per_day numeric,pay_model text,offered_amount_egp numeric,expected_tasks text,equipment_notes text,requester_label text,applications_count bigint)
language plpgsql stable security definer set search_path=public,auth,pg_temp as $$
declare v_platform boolean:=false;v_company_org uuid;v_areas text[];
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select m.organization_id,cp.service_areas into v_company_org,v_areas
 from public.memberships m join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 where m.user_id=auth.uid() and m.member_role='staff' and cp.company_status='active'
 order by cp.updated_at desc limit 1;
 if v_company_org is null then
  select p.service_areas into v_areas from public.platform_courier_profiles p where p.user_id=auth.uid() and p.approval_status='approved';
  v_platform:=found;
 end if;
 if not v_platform and v_company_org is null then raise exception 'هذه الخدمة متاحة للمندوبين المعتمدين فقط'; end if;
 if coalesce(cardinality(v_areas),0)=0 then raise exception 'حدد مناطق العمل في ملف المندوب قبل التقديم على الحجوزات'; end if;
 return query
 select b.id,b.title,b.work_description,b.city,b.area,b.starts_at,b.ends_at,b.work_days,b.hours_per_day,b.pay_model,b.offered_amount_egp,b.expected_tasks,b.equipment_notes,
  case when b.requester_kind='individual' then 'عميل من معارف' else coalesce(o.name,'جهة عمل على معارف') end,
  (select count(*) from public.maaref_temp_courier_applications a where a.booking_id=b.id and a.status='submitted')
 from public.maaref_temp_courier_bookings b left join public.organizations o on o.id=b.requester_organization_id
 where b.status='open' and b.starts_at>now() and b.requester_user_id<>auth.uid()
  and exists(select 1 from unnest(v_areas) ar(value) where
   lower(trim(ar.value)) in ('all','الكل','كل المناطق') or lower(trim(ar.value))=lower(trim(b.city))
   or lower(trim(ar.value))=lower(trim(b.area)) or lower(trim(ar.value))=lower(trim(b.city||' - '||b.area))
   or lower(trim(b.city)) like '%'||lower(trim(ar.value))||'%' or lower(trim(b.area)) like '%'||lower(trim(ar.value))||'%'
   or lower(trim(ar.value)) like '%'||lower(trim(b.city))||'%')
  and not exists(select 1 from public.maaref_temp_courier_applications a where a.booking_id=b.id and a.courier_user_id=auth.uid() and a.status in ('submitted','accepted'))
  and not exists(select 1 from public.maaref_temp_courier_bookings x where x.selected_courier_user_id=auth.uid() and x.status in ('booked','active') and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)'))
 order by b.starts_at asc;
end $$;

create or replace function public.apply_for_temp_courier_booking(p_booking_id uuid,p_proposed_amount_egp numeric,p_message text)
returns uuid language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype;v_app uuid;v_source text;v_org uuid;v_areas text[];
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id for update;
 if not found or v_booking.status<>'open' or v_booking.starts_at<=now() then raise exception 'الحجز لم يعد متاحًا'; end if;
 if v_booking.requester_user_id=auth.uid() then raise exception 'لا يمكنك التقديم على حجزك'; end if;
 select m.organization_id,cp.service_areas into v_org,v_areas
 from public.memberships m join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 where m.user_id=auth.uid() and m.member_role='staff' and cp.company_status='active'
 order by cp.updated_at desc limit 1;
 if v_org is not null then v_source:='company';
 else
  select p.service_areas into v_areas from public.platform_courier_profiles p where p.user_id=auth.uid() and p.approval_status='approved';
  if not found then raise exception 'يجب أن يكون حسابك مندوبًا معتمدًا أو عضوًا نشطًا بشركة توصيل'; end if;
  v_source:='platform';
 end if;
 if coalesce(cardinality(v_areas),0)=0 or not exists(select 1 from unnest(v_areas) ar(value) where
  lower(trim(ar.value)) in ('all','الكل','كل المناطق') or lower(trim(ar.value))=lower(trim(v_booking.city))
  or lower(trim(ar.value))=lower(trim(v_booking.area)) or lower(trim(ar.value))=lower(trim(v_booking.city||' - '||v_booking.area))
  or lower(trim(v_booking.city)) like '%'||lower(trim(ar.value))||'%' or lower(trim(v_booking.area)) like '%'||lower(trim(ar.value))||'%'
  or lower(trim(ar.value)) like '%'||lower(trim(v_booking.city))||'%') then raise exception 'هذا الحجز خارج مناطق العمل المحددة في ملفك'; end if;
 perform pg_advisory_xact_lock(hashtext(auth.uid()::text));
 if exists(select 1 from public.maaref_temp_courier_bookings x where x.selected_courier_user_id=auth.uid() and x.status in ('booked','active') and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(v_booking.starts_at,v_booking.ends_at,'[)')) then
  raise exception 'لديك حجز عمل آخر يتعارض مع هذه المدة';
 end if;
 insert into public.maaref_temp_courier_applications(booking_id,courier_user_id,courier_source,courier_organization_id,proposed_amount_egp,message)
 values(p_booking_id,auth.uid(),v_source,v_org,greatest(coalesce(p_proposed_amount_egp,0),0),left(coalesce(p_message,''),1200))
 on conflict(booking_id,courier_user_id) do update set proposed_amount_egp=excluded.proposed_amount_egp,message=excluded.message,status='submitted',updated_at=now()
 returning id into v_app;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(p_booking_id,auth.uid(),'courier_applied',jsonb_build_object('application_id',v_app,'courier_source',v_source,'courier_organization_id',v_org));
 perform private.queue_maaref_notification(v_booking.requester_user_id,'temp_application:'||v_app::text,'courier_booking','مندوب تقدم على طلبك',
  'وصل طلب تقديم جديد على حجز المندوب المؤقت. افتح معارف لمراجعة العرض واختيار المندوب.',
  case when v_booking.requester_kind='organization' then '/provider.html#temp-bookings' else '/customer.html#temp-bookings' end,
  jsonb_build_object('booking_id',p_booking_id,'application_id',v_app,'proposed_amount_egp',greatest(coalesce(p_proposed_amount_egp,0),0)));
 return v_app;
end $$;
revoke all on function public.list_available_temp_courier_bookings() from public,anon;
revoke all on function public.apply_for_temp_courier_booking(uuid,numeric,text) from public,anon;
grant execute on function public.list_available_temp_courier_bookings() to authenticated;
grant execute on function public.apply_for_temp_courier_booking(uuid,numeric,text) to authenticated;
