create or replace function public.bus_admin_record_driver_payment(p_driver_id uuid,p_amount numeric,p_method text default 'cash',p_note text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_id uuid; v_due numeric(12,2); v_paid numeric(12,2); v_remaining numeric(12,2);
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.manage'),false) then raise exception 'غير مصرح بتسجيل سداد السائق'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'قيمة السداد يجب أن تكون أكبر من صفر'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=p_driver_id) then raise exception 'السائق غير موجود'; end if;
 select coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0) into v_due
 from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
 where t.driver_id=p_driver_id and t.status='completed' and b.status='boarded';
 select coalesce(sum(amount_egp),0) into v_paid from public.bus_driver_wallet_payments where driver_id=p_driver_id;
 v_remaining:=greatest(v_due-v_paid,0);
 if v_remaining<=0 then raise exception 'لا توجد مستحقات حالية مسجلة على هذا السائق'; end if;
 if round(p_amount,2)>v_remaining then raise exception 'المبلغ أكبر من المتبقي المستحق على السائق: % جنيه',v_remaining; end if;
 insert into public.bus_driver_wallet_payments(driver_id,amount_egp,payment_method,reference_note,received_by)
 values(p_driver_id,round(p_amount,2),coalesce(nullif(trim(p_method),''),'cash'),nullif(trim(p_note),''),auth.uid())
 returning id into v_id;
 return jsonb_build_object('ok',true,'payment_id',v_id,'remaining_due_egp',v_remaining-round(p_amount,2));
end $$;
revoke all on function public.bus_admin_record_driver_payment(uuid,numeric,text,text) from public,anon;
grant execute on function public.bus_admin_record_driver_payment(uuid,numeric,text,text) to authenticated;