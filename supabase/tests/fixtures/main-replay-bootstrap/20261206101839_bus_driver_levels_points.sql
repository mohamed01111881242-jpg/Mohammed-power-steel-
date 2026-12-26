create table if not exists public.bus_driver_rewards_config(
 id boolean primary key default true check(id),
 points_per_completed_trip integer not null default 10 check(points_per_completed_trip between 0 and 10000),
 silver_points integer not null default 100 check(silver_points>=1),
 gold_points integer not null default 300 check(gold_points>silver_points),
 updated_at timestamptz not null default now(),
 updated_by uuid
);
insert into public.bus_driver_rewards_config(id) values(true) on conflict(id) do nothing;
alter table public.bus_driver_rewards_config enable row level security;
drop policy if exists "bus driver rewards config read" on public.bus_driver_rewards_config;
create policy "bus driver rewards config read" on public.bus_driver_rewards_config for select to authenticated using(true);
revoke insert,update,delete on public.bus_driver_rewards_config from anon,authenticated;
grant select on public.bus_driver_rewards_config to authenticated;

create or replace function public.bus_admin_set_driver_rewards_config(p_points_per_trip integer,p_silver_points integer,p_gold_points integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.manage'),false) then raise exception 'غير مصرح بتعديل نظام مكافآت السائقين'; end if;
 if p_points_per_trip<0 or p_points_per_trip>10000 or p_silver_points<1 or p_gold_points<=p_silver_points then raise exception 'تحقق من النقاط: الذهبي يجب أن يكون أعلى من الفضي'; end if;
 update public.bus_driver_rewards_config set points_per_completed_trip=p_points_per_trip,silver_points=p_silver_points,gold_points=p_gold_points,updated_at=now(),updated_by=auth.uid() where id=true;
 return jsonb_build_object('ok',true,'points_per_trip',p_points_per_trip,'silver_points',p_silver_points,'gold_points',p_gold_points);
end $$;
revoke all on function public.bus_admin_set_driver_rewards_config(integer,integer,integer) from public,anon;
grant execute on function public.bus_admin_set_driver_rewards_config(integer,integer,integer) to authenticated;

create or replace function public.bus_driver_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare
 v_uid uuid:=auth.uid(); v_rate numeric(5,2); v_gross numeric(12,2); v_due numeric(12,2); v_paid numeric(12,2);
 v_trips integer; v_bookings integer; v_points integer; v_points_per_trip integer; v_silver integer; v_gold integer;
 v_level text; v_next_level text; v_next_points integer; v_progress numeric(5,2);
 v_payments jsonb; v_history jsonb;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=v_uid) then raise exception 'لا يوجد ملف سائق لهذا الحساب'; end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select points_per_completed_trip,silver_points,gold_points into v_points_per_trip,v_silver,v_gold from public.bus_driver_rewards_config where id=true;
 select coalesce(sum(b.total_fare),0),coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0),count(distinct t.id),count(b.id)
 into v_gross,v_due,v_trips,v_bookings
 from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
 where t.driver_id=v_uid and t.status='completed' and b.status='boarded';
 select count(*)::integer into v_trips from public.bus_trips where driver_id=v_uid and status='completed';
 v_points:=v_trips*coalesce(v_points_per_trip,0);
 v_level:=case when v_points>=coalesce(v_gold,300) then 'ذهبي' when v_points>=coalesce(v_silver,100) then 'فضي' else 'برونزي' end;
 v_next_level:=case when v_level='برونزي' then 'فضي' when v_level='فضي' then 'ذهبي' else null end;
 v_next_points:=case when v_level='برونزي' then v_silver when v_level='فضي' then v_gold else null end;
 v_progress:=case when v_next_points is null then 100 else least(100,round(v_points::numeric/v_next_points*100,2)) end;
 select coalesce(sum(amount_egp),0) into v_paid from public.bus_driver_wallet_payments where driver_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_egp',p.amount_egp,'payment_method',p.payment_method,'reference_note',p.reference_note,'received_at',p.received_at) order by p.received_at desc),'[]'::jsonb)
 into v_payments from (select * from public.bus_driver_wallet_payments where driver_id=v_uid order by received_at desc limit 30) p;
 select coalesce(jsonb_agg(jsonb_build_object('trip_id',x.trip_id,'route_label',x.route_label,'ended_at',x.ended_at,'bookings_count',x.bookings_count,'collected_egp',x.collected_egp,'commission_percent',x.commission_percent,'platform_due_egp',x.platform_due_egp) order by x.ended_at desc),'[]'::jsonb)
 into v_history from (
  select t.id trip_id,t.route_label,t.ended_at,count(b.id)::int bookings_count,coalesce(sum(b.total_fare),0)::numeric(12,2) collected_egp,
   t.platform_commission_percent commission_percent,coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0)::numeric(12,2) platform_due_egp
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=v_uid and t.status='completed' and b.status='boarded'
  group by t.id,t.route_label,t.ended_at,t.platform_commission_percent order by t.ended_at desc limit 30
 ) x;
 return jsonb_build_object('commission_percent',v_rate,'gross_collected_egp',v_gross,'platform_due_egp',v_due,'paid_to_platform_egp',v_paid,'remaining_due_egp',greatest(v_due-v_paid,0),
 'completed_trips',v_trips,'completed_bookings',v_bookings,'payments',v_payments,'history',v_history,
 'driver_points',v_points,'points_per_completed_trip',v_points_per_trip,'driver_level',v_level,'next_level',v_next_level,
 'next_level_points',v_next_points,'points_to_next_level',case when v_next_points is null then 0 else greatest(v_next_points-v_points,0) end,
 'level_progress_percent',v_progress,'silver_points',v_silver,'gold_points',v_gold);
end $$;
revoke all on function public.bus_driver_wallet_summary() from public,anon;
grant execute on function public.bus_driver_wallet_summary() to authenticated;