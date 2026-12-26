-- Notify the facility owner when a customer requests a court booking,
-- and notify the relevant party when an active booking changes status.
-- Uses Maaref's existing notification queue; no new delivery provider is introduced.

create or replace function private.notify_sports_booking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_user_id uuid;
  v_facility_name text;
  v_court_name text;
  v_when text;
  v_body text;
  v_status_label text;
  v_actor uuid;
begin
  select f.owner_user_id, f.name, c.name
    into v_owner_user_id, v_facility_name, v_court_name
  from public.sports_courts c
  join public.sports_facilities f on f.id = c.facility_id
  where c.id = new.court_id;

  if v_owner_user_id is null then
    return new;
  end if;

  v_when := to_char(new.starts_at at time zone 'Africa/Cairo', 'DD/MM/YYYY HH24:MI')
    || ' – ' || to_char(new.ends_at at time zone 'Africa/Cairo', 'HH24:MI');
  v_body := left(coalesce(v_facility_name, 'ملعب') || ' · '
    || coalesce(v_court_name, 'ملعب فرعي') || ' · ' || v_when, 220);
  v_actor := auth.uid();

  if tg_op = 'INSERT' then
    if new.status = 'requested' then
      perform private.queue_maaref_notification(
        v_owner_user_id,
        'sports-booking-created:' || new.id::text,
        'system',
        'طلب حجز ملعب جديد',
        v_body,
        'sports-owner.html',
        jsonb_build_object('booking_id', new.id, 'facility_id', (select facility_id from public.sports_courts where id = new.court_id), 'court_id', new.court_id, 'status', new.status)
      );
    end if;
    return new;
  end if;

  if new.status is not distinct from old.status then
    return new;
  end if;

  v_status_label := case new.status
    when 'confirmed' then 'تم تأكيد حجز الملعب'
    when 'rejected' then 'تم رفض طلب حجز الملعب'
    when 'cancelled' then 'تم إلغاء حجز الملعب'
    when 'completed' then 'اكتمل حجز الملعب'
    else 'تم تحديث حالة حجز الملعب'
  end;
  v_body := left(v_status_label || ' · ' || v_body, 220);

  -- Notify the other party for normal customer/owner actions. If a trusted
  -- backend/admin changes the row, notify both parties.
  if v_actor is null or v_actor <> new.customer_user_id then
    perform private.queue_maaref_notification(
      new.customer_user_id,
      'sports-booking-status:' || new.id::text || ':' || new.status,
      'system',
      v_status_label,
      v_body,
      'sports.html',
      jsonb_build_object('booking_id', new.id, 'court_id', new.court_id, 'status', new.status)
    );
  end if;

  if v_actor is null or v_actor <> v_owner_user_id then
    perform private.queue_maaref_notification(
      v_owner_user_id,
      'sports-booking-status-owner:' || new.id::text || ':' || new.status,
      'system',
      v_status_label,
      v_body,
      'sports-owner.html',
      jsonb_build_object('booking_id', new.id, 'court_id', new.court_id, 'status', new.status)
    );
  end if;

  return new;
end;
$$;

revoke all on function private.notify_sports_booking() from public, anon, authenticated;
drop trigger if exists sports_notify_booking_after_insert on public.sports_bookings;
drop trigger if exists sports_notify_booking_after_status_update on public.sports_bookings;
create trigger sports_notify_booking_after_insert
after insert on public.sports_bookings
for each row execute function private.notify_sports_booking();
create trigger sports_notify_booking_after_status_update
after update of status on public.sports_bookings
for each row execute function private.notify_sports_booking();
