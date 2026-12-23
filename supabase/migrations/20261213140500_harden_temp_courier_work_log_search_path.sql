-- Harden temporary courier work-log RPC against search_path shadowing.
-- All non-system objects are schema-qualified after clearing the function search path.
create or replace function public.log_temp_courier_work_item(
  p_booking_id uuid,
  p_entry_type text,
  p_description text,
  p_proof_url text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  b public.maaref_temp_courier_bookings%rowtype;
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول';
  end if;

  if p_entry_type not in ('task','delivery','break','incident','note') then
    raise exception 'نوع السجل غير صالح';
  end if;

  if length(trim(coalesce(p_description,''))) < 2 then
    raise exception 'اكتب وصفًا مختصرًا';
  end if;

  if p_proof_url is not null and p_proof_url !~ '^https://' then
    raise exception 'رابط الإثبات يجب أن يكون آمنًا';
  end if;

  select *
    into b
    from public.maaref_temp_courier_bookings
   where id = p_booking_id
   for update;

  if not found or b.status <> 'active' then
    raise exception 'تسجيل المهام متاح أثناء العمل فقط';
  end if;

  if not (
    b.selected_courier_user_id = auth.uid()
    or b.requester_user_id = auth.uid()
    or public.maaref_temp_courier_is_requester(auth.uid(), b.requester_organization_id)
  ) then
    raise exception 'غير مصرح لك';
  end if;

  insert into public.maaref_temp_courier_work_logs
    (booking_id, actor_user_id, entry_type, description, proof_url)
  values
    (p_booking_id, auth.uid(), p_entry_type, left(trim(p_description),1200), p_proof_url)
  returning id into v_id;

  insert into public.maaref_temp_courier_events
    (booking_id, actor_user_id, event_type, details)
  values
    (p_booking_id, auth.uid(), 'work_log_added',
     jsonb_build_object('work_log_id',v_id,'entry_type',p_entry_type));

  return v_id;
end
$function$;
