create table if not exists public.bus_platform_settings (
  id boolean primary key default true check (id),
  platform_commission_percent numeric(5,2) null check (platform_commission_percent is null or (platform_commission_percent >= 0 and platform_commission_percent <= 100)),
  updated_at timestamptz not null default now(),
  updated_by uuid null
);
insert into public.bus_platform_settings(id,platform_commission_percent)
values(true,null) on conflict(id) do nothing;

create table if not exists public.bus_driver_wallet_payments (
 id uuid primary key default gen_random_uuid(),
 driver_id uuid not null references public.bus_driver_profiles(user_id) on delete cascade,
 amount_egp numeric(12,2) not null check(amount_egp > 0),
 payment_method text not null default 'cash',
 reference_note text,
 received_by uuid,
 received_at timestamptz not null default now(),
 created_at timestamptz not null default now()
);
create index if not exists bus_driver_wallet_payments_driver_idx on public.bus_driver_wallet_payments(driver_id,received_at desc);

alter table public.bus_platform_settings enable row level security;
alter table public.bus_driver_wallet_payments enable row level security;
drop policy if exists "bus wallet settings read authenticated" on public.bus_platform_settings;
create policy "bus wallet settings read authenticated" on public.bus_platform_settings for select to authenticated using(true);
drop policy if exists "bus driver reads own payments" on public.bus_driver_wallet_payments;
create policy "bus driver reads own payments" on public.bus_driver_wallet_payments for select to authenticated using(driver_id=(select auth.uid()) or (select private.is_platform_admin()));
revoke insert,update,delete on public.bus_platform_settings from anon,authenticated;
revoke insert,update,delete on public.bus_driver_wallet_payments from anon,authenticated;
grant select on public.bus_platform_settings, public.bus_driver_wallet_payments to authenticated;

create or replace function public.bus_driver_wallet_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,private
as $$
declare
 v_uid uuid := auth.uid();
 v_rate numeric(5,2);
 v_gross numeric(12,2);
 v_due numeric(12,2);
 v_paid numeric(12,2);
 v_trips integer;
 v_bookings integer;
 v_payments jsonb;
 v_history jsonb;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=v_uid) then
  raise exception 'لا يوجد ملف سائق لهذا الحساب';
 end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select coalesce(sum(b.total_fare),0),count(distinct t.id),count(b.id)
 into v_gross,v_trips,v_bookings
 from public.bus_trips t
 join public.bus_bookings b on b.trip_id=t.id
 where t.driver_id=v_uid and t.status='completed' and b.status='boarded';
 v_due:=case when v_rate is null then 0 else round(v_gross*v_rate/100,2) end;
 select coalesce(sum(amount_egp),0) into v_paid from public.bus_driver_wallet_payments where driver_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',p.id,'amount_egp',p.amount_egp,'payment_method',p.payment_method,
   'reference_note',p.reference_note,'received_at',p.received_at
 ) order by p.received_at desc),'[]'::jsonb)
 into v_payments from (
  select * from public.bus_driver_wallet_payments where driver_id=v_uid order by received_at desc limit 30
 ) p;
 select coalesce(jsonb_agg(jsonb_build_object(
   'trip_id',x.trip_id,'route_label',x.route_label,'ended_at',x.ended_at,
   'bookings_count',x.bookings_count,'collected_egp',x.collected_egp
 ) order by x.ended_at desc),'[]'::jsonb)
 into v_history from (
  select t.id trip_id,t.route_label,t.ended_at,count(b.id)::int bookings_count,
         coalesce(sum(b.total_fare),0)::numeric(12,2) collected_egp
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=v_uid and t.status='completed' and b.status='boarded'
  group by t.id,t.route_label,t.ended_at order by t.ended_at desc limit 30
 ) x;
 return jsonb_build_object(
  'commission_percent',v_rate,
  'gross_collected_egp',v_gross,
  'platform_due_egp',v_due,
  'paid_to_platform_egp',v_paid,
  'remaining_due_egp',greatest(v_due-v_paid,0),
  'completed_trips',v_trips,
  'completed_bookings',v_bookings,
  'payments',v_payments,
  'history',v_history
 );
end;
$$;
revoke all on function public.bus_driver_wallet_summary() from public,anon;
grant execute on function public.bus_driver_wallet_summary() to authenticated;