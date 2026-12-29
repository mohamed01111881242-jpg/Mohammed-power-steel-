-- Notify the driver, confirmed/boarded passengers, and waiting-list users
-- only when the 90-minute expiry worker closes a trip.
create or replace function private.notify_bus_trip_auto_closed()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid;
begin
  if old.status not in ('open','full')
     or new.status <> 'completed'
     or old.opened_at is null
     or old.opened_at > now() - interval '90 minutes' then
    return new;
  end if;

  if new.driver_id is not null then
    perform private.queue_maaref_notification(
      new.driver_id,
      'bus-trip-auto-closed-driver:' || new.id::text,
      'delivery',
      'انتهت رحلتك تلقائيًا',
      'تم إغلاق الرحلة تلقائيًا بعد مرور 90 دقيقة من بدايتها.',
      'bus.html',
      jsonb_build_object('trip_id', new.id, 'reason', 'auto_closed_after_90_minutes')
    );
  end if;

  for v_user_id in
    select distinct b.customer_id
    from public.bus_bookings b
    where b.trip_id = new.id
      and b.status in ('confirmed','boarded')
      and b.customer_id is not null
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'bus-trip-auto-closed-passenger:' || new.id::text || ':' || v_user_id::text,
      'delivery',
      'انتهت رحلة الباص',
      'تم إغلاق الرحلة تلقائيًا بعد مرور 90 دقيقة من بدايتها. يظل سجل حجزك محفوظًا.',
      'bus.html',
      jsonb_build_object('trip_id', new.id, 'reason', 'auto_closed_after_90_minutes')
    );
  end loop;

  for v_user_id in
    select distinct w.customer_id
    from public.bus_waitlist w
    where w.trip_id = new.id
      and w.status = 'waiting'
      and w.customer_id is not null
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'bus-trip-auto-closed-waitlist:' || new.id::text || ':' || v_user_id::text,
      'delivery',
      'أُغلقت رحلة الباص',
      'انتهت الرحلة، ولن يتم تحويل طلب الانتظار إلى حجز في هذه الرحلة.',
      'bus.html',
      jsonb_build_object('trip_id', new.id, 'reason', 'auto_closed_after_90_minutes')
    );
  end loop;

  return new;
end;
$function$;

drop trigger if exists bus_trip_auto_close_notifications on public.bus_trips;
create trigger bus_trip_auto_close_notifications
after update of status on public.bus_trips
for each row
when (old.status in ('open','full') and new.status = 'completed')
execute function private.notify_bus_trip_auto_closed();

revoke all on function private.notify_bus_trip_auto_closed() from public, anon, authenticated;
