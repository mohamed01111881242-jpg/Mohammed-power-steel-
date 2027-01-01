create or replace function public.process_courier_start_reminders()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
 r record;
 v_count integer:=0;
 v_local timestamp without time zone;
begin
 v_local:=now() at time zone 'Africa/Cairo';
 for r in
  select a.id,a.user_id,a.place_label,a.radius_m,
   private.courier_shift_start_time(a.user_id,a.courier_source,a.organization_id,v_local::date,a.start_time) as shift_start_time
  from public.courier_start_assignments a
  where a.is_active and v_local::date between a.active_from and a.active_until
 loop
  if r.shift_start_time is not null
   and v_local::time >= (r.shift_start_time-interval '30 minutes')
   and v_local::time < r.shift_start_time
   and not exists(select 1 from public.courier_start_reminder_log l where l.assignment_id=r.id and l.work_date=v_local::date)
  then
   insert into public.courier_start_reminder_log(assignment_id,user_id,work_date)
   values(r.id,r.user_id,v_local::date) on conflict do nothing;
   if found then
    perform private.queue_maaref_notification(
     r.user_id,'courier_start_reminder:'||r.id::text||':'||v_local::date::text,'courier_shift',
     'تنبيه: باقي 30 دقيقة على بداية الوردية',
     'استعد للتوجه إلى نقطة البداية: '||r.place_label||'. موعد الوردية حسب الجدول المعتمد. افتح التطبيق لتأكيد استلام التنبيه.',
     'courier.html',jsonb_build_object('assignment_id',r.id,'radius_m',r.radius_m,'start_time',r.shift_start_time,'reminder_minutes',30)
    );
    v_count:=v_count+1;
   end if;
  end if;
 end loop;
 return v_count;
end;
$function$;