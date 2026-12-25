
create or replace function public.create_temp_courier_booking(
 p_organization_id uuid,p_title text,p_work_description text,p_city text,p_area text,p_work_address text,
 p_starts_at timestamptz,p_ends_at timestamptz,p_work_days integer,p_hours_per_day numeric,
 p_pay_model text,p_offered_amount_egp numeric,p_expected_tasks text,p_equipment_notes text,
 p_contact_name text,p_contact_phone text
) returns uuid language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_id uuid; v_kind text; v_date_count integer; v_expected_end timestamptz;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if coalesce(trim(p_title),'')='' or coalesce(trim(p_work_description),'')='' or coalesce(trim(p_city),'')='' or coalesce(trim(p_area),'')='' then raise exception 'أكمل عنوان العمل والوصف والمنطقة'; end if;
 if coalesce(trim(p_contact_name),'')='' or coalesce(trim(p_contact_phone),'')='' then raise exception 'أدخل اسم ورقم مسؤول التواصل'; end if;
 if p_starts_at<now() or p_starts_at>now()+interval '90 days' or p_ends_at<=p_starts_at then raise exception 'موعد العمل غير صالح'; end if;
 if p_work_days not between 1 and 30 or p_hours_per_day not between 1 and 16 then raise exception 'مدة العمل أو عدد الساعات غير صالح'; end if;
 v_date_count:=((p_ends_at at time zone 'Africa/Cairo')::date-(p_starts_at at time zone 'Africa/Cairo')::date)+1;
 if v_date_count<>p_work_days then raise exception 'عدد أيام العمل يجب أن يطابق عدد التواريخ بين البداية والنهاية'; end if;
 v_expected_end:=p_starts_at+make_interval(days=>p_work_days-1,mins=>round(p_hours_per_day*60)::integer);
 if abs(extract(epoch from (p_ends_at-v_expected_end)))>900 then raise exception 'موعد الانتهاء يجب أن يطابق عدد الأيام والساعات اليومية المحددة'; end if;
 if p_pay_model not in ('fixed_day','fixed_total','negotiable') or coalesce(p_offered_amount_egp,0)<0 then raise exception 'طريقة الأجر غير صالحة'; end if;
 if p_organization_id is null then v_kind:='individual';
 else
  if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) then raise exception 'لا تملك صلاحية الحجز لهذا النشاط'; end if;
  v_kind:='organization';
 end if;
 insert into public.maaref_temp_courier_bookings(requester_user_id,requester_organization_id,requester_kind,title,work_description,city,area,work_address,starts_at,ends_at,work_days,hours_per_day,pay_model,offered_amount_egp,expected_tasks,equipment_notes,requester_contact_name,requester_contact_phone)
 values(auth.uid(),p_organization_id,v_kind,trim(p_title),trim(p_work_description),trim(p_city),trim(p_area),nullif(trim(p_work_address),''),p_starts_at,p_ends_at,p_work_days,p_hours_per_day,p_pay_model,p_offered_amount_egp,nullif(trim(p_expected_tasks),''),nullif(trim(p_equipment_notes),''),trim(p_contact_name),trim(p_contact_phone))
 returning id into v_id;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_id,auth.uid(),'booking_created',jsonb_build_object('requester_kind',v_kind,'days',p_work_days,'hours_per_day',p_hours_per_day));
 return v_id;
end $$;
