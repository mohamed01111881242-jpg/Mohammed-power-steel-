
create or replace function public.trigger_temp_courier_sos(
 p_booking_id uuid,p_latitude double precision,p_longitude double precision,p_details text default ''
) returns jsonb
language plpgsql security definer set search_path=public,auth,private,pg_temp as $$
declare b public.maaref_temp_courier_bookings%rowtype; v_incident uuid; v_admin uuid; v_map text;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'يجب إرسال موقع صحيح لتفعيل الاستغاثة'; end if;
 select * into b from public.maaref_temp_courier_bookings where id=p_booking_id and selected_courier_user_id=auth.uid() for update;
 if not found or b.status not in ('booked','active') then raise exception 'الاستغاثة متاحة للمندوب المسند إليه حجز نشط أو مؤكد فقط'; end if;
 v_map:='https://www.google.com/maps?q='||p_latitude::text||','||p_longitude::text;
 insert into public.maaref_temp_courier_incidents(booking_id,reported_by,incident_type,description,evidence,status_before_dispute)
 values(p_booking_id,auth.uid(),'safety',
  left('نداء استغاثة SOS من المندوب. الموقع: '||v_map||'. التفاصيل: '||coalesce(trim(p_details),'لم يضف المندوب تفاصيل.'),2000),
  jsonb_build_array(jsonb_build_object('latitude',p_latitude,'longitude',p_longitude,'maps_url',v_map,'captured_at',now())),
  b.status
 ) returning id into v_incident;
 update public.maaref_temp_courier_bookings set status='disputed',updated_at=now() where id=p_booking_id;
 update public.maaref_temp_courier_settlements set status='disputed',updated_at=now() where booking_id=p_booking_id and status='pending';
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(p_booking_id,auth.uid(),'courier_sos_triggered',jsonb_build_object('incident_id',v_incident,'maps_url',v_map));
 perform private.queue_maaref_notification(b.requester_user_id,'temp_sos:'||v_incident::text||':requester','courier_safety','استغاثة عاجلة من المندوب',
  'أرسل المندوب نداء استغاثة أثناء حجز العمل المؤقت. افتح الخريطة واتصل به فورًا: '||v_map,
  case when b.requester_kind='organization' then '/provider.html#temp-bookings' else '/customer.html#temp-bookings' end,
  jsonb_build_object('booking_id',p_booking_id,'incident_id',v_incident,'maps_url',v_map));
 select u.id into v_admin from auth.users u where lower(u.email)='mohamed01111881242@gmail.com' limit 1;
 if v_admin is not null and v_admin<>b.requester_user_id then
  perform private.queue_maaref_notification(v_admin,'temp_sos:'||v_incident::text||':admin','courier_safety','SOS مندوب — يلزم تدخل الإدارة',
   'تم استلام نداء استغاثة في حجز مندوب مؤقت. الموقع: '||v_map,
   '/admin.html#temp-courier-incidents',
   jsonb_build_object('booking_id',p_booking_id,'incident_id',v_incident,'courier_user_id',auth.uid(),'maps_url',v_map));
 end if;
 return jsonb_build_object('status','sos_sent','incident_id',v_incident,'maps_url',v_map);
end $$;
revoke all on function public.trigger_temp_courier_sos(uuid,double precision,double precision,text) from public,anon;
grant execute on function public.trigger_temp_courier_sos(uuid,double precision,double precision,text) to authenticated;
