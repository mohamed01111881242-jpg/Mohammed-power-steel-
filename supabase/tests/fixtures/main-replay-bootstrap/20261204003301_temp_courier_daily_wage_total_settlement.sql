
create or replace function public.confirm_temp_courier_booking(p_booking_id uuid)
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare b public.maaref_temp_courier_bookings%rowtype; v_is_requester boolean; v_is_courier boolean; v_settlement uuid; v_total numeric;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select * into b from public.maaref_temp_courier_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 v_is_requester:=b.requester_user_id=auth.uid() or public.maaref_temp_courier_is_requester(auth.uid(),b.requester_organization_id);
 v_is_courier:=b.selected_courier_user_id=auth.uid();
 if not(v_is_requester or v_is_courier) then raise exception 'غير مصرح لك بتأكيد هذا الحجز'; end if;
 if b.status not in ('completed','disputed') or b.checked_out_at is null then raise exception 'لا يمكن تأكيد العمل قبل تسجيل الانصراف لجميع الأيام'; end if;
 if b.status='disputed' then raise exception 'الحجز عليه اعتراض مفتوح'; end if;
 update public.maaref_temp_courier_bookings
 set requester_confirmed_at=case when v_is_requester then coalesce(requester_confirmed_at,now()) else requester_confirmed_at end,
     courier_confirmed_at=case when v_is_courier then coalesce(courier_confirmed_at,now()) else courier_confirmed_at end,
     updated_at=now()
 where id=p_booking_id returning * into b;
 if b.requester_confirmed_at is not null and b.courier_confirmed_at is not null then
  if b.accepted_amount_egp is null or b.accepted_amount_egp<=0 then raise exception 'لا يوجد أجر متفق عليه؛ يلزم مراجعة الإدارة'; end if;
  v_total:=case when b.pay_model='fixed_day' then b.accepted_amount_egp*b.work_days else b.accepted_amount_egp end;
  insert into public.maaref_temp_courier_settlements(booking_id,payer_user_id,payee_user_id,amount_egp)
  values(b.id,b.requester_user_id,b.selected_courier_user_id,v_total)
  on conflict(booking_id) do nothing returning id into v_settlement;
  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(b.id,auth.uid(),'both_sides_confirmed',jsonb_build_object('settlement_created',v_settlement is not null,'settlement_amount_egp',v_total,'pay_model',b.pay_model));
 end if;
 return jsonb_build_object('status','confirmed','requester_confirmed',b.requester_confirmed_at is not null,
  'courier_confirmed',b.courier_confirmed_at is not null,'settlement_created',b.requester_confirmed_at is not null and b.courier_confirmed_at is not null,
  'settlement_amount_egp',case when b.requester_confirmed_at is not null and b.courier_confirmed_at is not null then v_total else null end);
end $$;

drop function if exists public.list_my_temp_courier_bookings();
create function public.list_my_temp_courier_bookings()
returns table(
 booking_id uuid,title text,city text,area text,starts_at timestamptz,ends_at timestamptz,status text,requester_kind text,
 selected_courier_user_id uuid,selected_courier_source text,accepted_amount_egp numeric,pay_model text,work_days integer,hours_per_day numeric,
 work_description text,requester_contact_name text,requester_contact_phone text,work_address text,checked_in_at timestamptz,
 checked_out_at timestamptz,requester_confirmed_at timestamptz,courier_confirmed_at timestamptz
) language sql stable security definer set search_path=public,auth,pg_temp as $$
 select b.id,b.title,b.city,b.area,b.starts_at,b.ends_at,b.status,b.requester_kind,b.selected_courier_user_id,b.selected_courier_source,b.accepted_amount_egp,b.pay_model,b.work_days,b.hours_per_day,b.work_description,b.requester_contact_name,b.requester_contact_phone,b.work_address,
  coalesce((select min(a.checked_in_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id),b.checked_in_at),
  coalesce((select max(a.checked_out_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id),b.checked_out_at),
  b.requester_confirmed_at,b.courier_confirmed_at
 from public.maaref_temp_courier_bookings b
 where auth.uid() is not null and (b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')))
 order by b.created_at desc
$$;
revoke all on function public.confirm_temp_courier_booking(uuid) from public,anon;
revoke all on function public.list_my_temp_courier_bookings() from public,anon;
grant execute on function public.confirm_temp_courier_booking(uuid) to authenticated;
grant execute on function public.list_my_temp_courier_bookings() to authenticated;
