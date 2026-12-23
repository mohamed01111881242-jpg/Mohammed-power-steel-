-- Data-backed demand insights for couriers (historical volume, not fabricated forecasts).
create or replace function public.get_my_courier_demand_insights()
returns jsonb
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_total bigint;v_areas jsonb;v_hours jsonb;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user)
  and not exists(
   select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
   where m.user_id=v_user and o.account_type='delivery_company'
  ) then raise exception 'هذه الميزة متاحة لحسابات المندوبين فقط' using errcode='42501'; end if;
 select count(*) into v_total from public.service_requests r
 where r.request_type='delivery' and r.created_at>=now()-interval '30 days'
  and coalesce(r.status,'') not in ('cancelled','rejected');
 select coalesce(jsonb_agg(jsonb_build_object('area',q.area,'orders',q.orders)),'[]'::jsonb) into v_areas
 from (
  select coalesce(nullif(trim(r.city),''),'منطقة غير محددة') area,count(*) orders
  from public.service_requests r
  where r.request_type='delivery' and r.created_at>=now()-interval '30 days'
   and coalesce(r.status,'') not in ('cancelled','rejected')
  group by 1 order by count(*) desc limit 5
 ) q;
 select coalesce(jsonb_agg(jsonb_build_object('hour',lpad(q.hour_of_day::text,2,'0')||':00','orders',q.orders)),'[]'::jsonb) into v_hours
 from (
  select extract(hour from (r.created_at at time zone 'Africa/Cairo'))::int as hour_of_day,count(*) orders
  from public.service_requests r
  where r.request_type='delivery' and r.created_at>=now()-interval '30 days'
   and coalesce(r.status,'') not in ('cancelled','rejected')
  group by 1 order by count(*) desc limit 4
 ) q;
 return jsonb_build_object(
  'period_days',30,'total_orders',v_total,'daily_average',round(v_total::numeric/30,2),
  'top_areas',v_areas,'peak_hours',v_hours,'generated_at',now(),
  'note','تحليل تاريخي للطلبات المسجلة خلال آخر 30 يومًا؛ لا يضمن توفر طلبات مستقبلية.'
 );
end;
$$;
revoke all on function public.get_my_courier_demand_insights() from public,anon;
grant execute on function public.get_my_courier_demand_insights() to authenticated;
