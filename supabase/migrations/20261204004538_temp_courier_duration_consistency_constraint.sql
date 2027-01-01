
do $$
begin
 if not exists(select 1 from pg_constraint where conrelid='public.maaref_temp_courier_bookings'::regclass and conname='maaref_temp_booking_duration_consistent') then
  alter table public.maaref_temp_courier_bookings add constraint maaref_temp_booking_duration_consistent
  check (
   abs(extract(epoch from (
    ends_at - (starts_at + make_interval(days=>work_days-1,mins=>round(hours_per_day*60)::integer))
   ))) <= 900
  );
 end if;
end $$;
