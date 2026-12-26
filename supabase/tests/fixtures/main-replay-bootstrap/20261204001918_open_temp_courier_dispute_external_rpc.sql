CREATE OR REPLACE FUNCTION public.open_temp_courier_dispute(p_booking_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'pg_temp'
AS $function$
declare v_booking public.maaref_temp_courier_bookings%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_reason,'')))<8 then raise exception 'اكتب سببًا واضحًا لا يقل عن 8 أحرف'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id for update;
 if not found or not (v_booking.requester_user_id=auth.uid() or v_booking.selected_courier_user_id=auth.uid()
   or exists(select 1 from public.memberships m where m.organization_id=v_booking.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))) then
  raise exception 'غير مصرح لك بفتح نزاع على هذا الحجز';
 end if;
 if v_booking.status not in ('booked','active','completed') then raise exception 'لا يمكن فتح نزاع على هذه الحالة'; end if;
 update public.maaref_temp_courier_bookings set status='disputed',updated_at=now() where id=p_booking_id;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(p_booking_id,auth.uid(),'dispute_opened',jsonb_build_object('reason',left(trim(p_reason),2000)));
end $function$;
