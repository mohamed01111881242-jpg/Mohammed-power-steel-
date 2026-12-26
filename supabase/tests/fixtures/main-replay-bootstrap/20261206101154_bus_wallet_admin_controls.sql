create or replace function public.bus_admin_set_wallet_commission(p_percent numeric)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.manage'),false) then
  raise exception 'غير مصرح بتعديل عمولة معارف';
 end if;
 if p_percent is null or p_percent<0 or p_percent>100 then raise exception 'أدخل نسبة من 0 إلى 100'; end if;
 update public.bus_platform_settings set platform_commission_percent=round(p_percent,2),updated_at=now(),updated_by=auth.uid() where id=true;
 return jsonb_build_object('ok',true,'commission_percent',round(p_percent,2));
end $$;
revoke all on function public.bus_admin_set_wallet_commission(numeric) from public,anon;
grant execute on function public.bus_admin_set_wallet_commission(numeric) to authenticated;

create or replace function public.bus_admin_record_driver_payment(p_driver_id uuid,p_amount numeric,p_method text default 'cash',p_note text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.manage'),false) then
  raise exception 'غير مصرح بتسجيل سداد السائق';
 end if;
 if p_amount is null or p_amount<=0 then raise exception 'قيمة السداد يجب أن تكون أكبر من صفر'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=p_driver_id) then raise exception 'السائق غير موجود'; end if;
 insert into public.bus_driver_wallet_payments(driver_id,amount_egp,payment_method,reference_note,received_by)
 values(p_driver_id,round(p_amount,2),coalesce(nullif(trim(p_method),''),'cash'),nullif(trim(p_note),''),auth.uid())
 returning id into v_id;
 return jsonb_build_object('ok',true,'payment_id',v_id);
end $$;
revoke all on function public.bus_admin_record_driver_payment(uuid,numeric,text,text) from public,anon;
grant execute on function public.bus_admin_record_driver_payment(uuid,numeric,text,text) to authenticated;

create or replace function public.bus_admin_wallet_overview()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare v_rate numeric(5,2); v_rows jsonb;
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.read'),false) then
  raise exception 'غير مصرح بعرض محافظ السائقين';
 end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select coalesce(jsonb_agg(jsonb_build_object(
  'driver_id',d.user_id,'full_name',d.full_name,'phone',d.phone,
  'gross_collected_egp',coalesce(g.gross,0),
  'platform_due_egp',case when v_rate is null then null else round(coalesce(g.gross,0)*v_rate/100,2) end,
  'paid_egp',coalesce(p.paid,0),
  'remaining_due_egp',case when v_rate is null then null else greatest(round(coalesce(g.gross,0)*v_rate/100,2)-coalesce(p.paid,0),0) end
 ) order by d.full_name),'[]'::jsonb)
 into v_rows
 from public.bus_driver_profiles d
 left join lateral (
  select coalesce(sum(b.total_fare),0) gross from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=d.user_id and t.status='completed' and b.status='boarded'
 ) g on true
 left join lateral (select coalesce(sum(amount_egp),0) paid from public.bus_driver_wallet_payments where driver_id=d.user_id) p on true;
 return jsonb_build_object('commission_percent',v_rate,'drivers',v_rows);
end $$;
revoke all on function public.bus_admin_wallet_overview() from public,anon;
grant execute on function public.bus_admin_wallet_overview() to authenticated;