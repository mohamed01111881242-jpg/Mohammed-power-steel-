
create or replace function public.bus_driver_respond_to_booking(p_booking_id uuid,p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_attempt public.bus_dispatch_attempts;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  select * into v_attempt
  from public.bus_dispatch_attempts
  where booking_id=p_booking_id and driver_id=v_uid and status='offered'
  order by attempt_no desc
  limit 1
  for update;
  if not found then raise exception 'انتهت مهلة هذا الطلب أو تم تحويله لسائق آخر'; end if;
  return public.bus_driver_respond_to_dispatch(v_attempt.id,p_accept);
end;
$$;
revoke all on function public.bus_driver_respond_to_booking(uuid,boolean) from public, anon;
grant execute on function public.bus_driver_respond_to_booking(uuid,boolean) to authenticated;

create or replace function private.bus_process_expired_dispatches()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row record;
  v_count integer := 0;
  v_offered boolean;
begin
  for v_row in
    select a.id,a.booking_id
    from public.bus_dispatch_attempts a
    join public.bus_bookings b on b.id=a.booking_id
    where a.status='offered' and a.expires_at<=now() and b.status='pending_driver'
    order by a.expires_at
    for update of a skip locked
    limit 100
  loop
    update public.bus_dispatch_attempts
      set status='expired',responded_at=now()
      where id=v_row.id and status='offered';
    v_offered := private.bus_offer_next_driver(v_row.booking_id);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.bus_process_expired_dispatches() from public, anon, authenticated;

do $$
begin
  if not exists (select 1 from cron.job where jobname='maaref-bus-dispatch-expiry') then
    perform cron.schedule(
      'maaref-bus-dispatch-expiry',
      '* * * * *',
      'select private.bus_process_expired_dispatches();'
    );
  end if;
end $$;
