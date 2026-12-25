create or replace function public.bus_admin_wallet_overview()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare v_rate numeric(5,2); v_rows jsonb; v_points_per_trip integer; v_silver integer; v_gold integer;
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.read'),false) then raise exception 'غير مصرح بعرض محافظ السائقين'; end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select points_per_completed_trip,silver_points,gold_points into v_points_per_trip,v_silver,v_gold from public.bus_driver_rewards_config where id=true;
 select coalesce(jsonb_agg(jsonb_build_object(
  'driver_id',d.user_id,'full_name',d.full_name,'phone',d.phone,
  'gross_collected_egp',coalesce(g.gross,0),'platform_due_egp',coalesce(g.due,0),
  'paid_egp',coalesce(p.paid,0),'remaining_due_egp',greatest(coalesce(g.due,0)-coalesce(p.paid,0),0),
  'completed_trips',coalesce(t.completed_trips,0),'driver_points',coalesce(t.completed_trips,0)*coalesce(v_points_per_trip,0),
  'driver_level',case when coalesce(t.completed_trips,0)*coalesce(v_points_per_trip,0)>=coalesce(v_gold,300) then 'ذهبي'
                      when coalesce(t.completed_trips,0)*coalesce(v_points_per_trip,0)>=coalesce(v_silver,100) then 'فضي' else 'برونزي' end
 ) order by d.full_name),'[]'::jsonb)
 into v_rows from public.bus_driver_profiles d
 left join lateral (
  select coalesce(sum(b.total_fare),0) gross,coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0) due
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=d.user_id and t.status='completed' and b.status='boarded'
 ) g on true
 left join lateral (select count(*)::integer completed_trips from public.bus_trips where driver_id=d.user_id and status='completed') t on true
 left join lateral (select coalesce(sum(amount_egp),0) paid from public.bus_driver_wallet_payments where driver_id=d.user_id) p on true;
 return jsonb_build_object('commission_percent',v_rate,'drivers',v_rows,'points_per_trip',v_points_per_trip,'silver_points',v_silver,'gold_points',v_gold);
end $$;
revoke all on function public.bus_admin_wallet_overview() from public,anon;
grant execute on function public.bus_admin_wallet_overview() to authenticated;