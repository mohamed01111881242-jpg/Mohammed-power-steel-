-- Start and end the assisting courier's bounded participation on the original request.
-- The primary courier remains the sole owner of the delivery lifecycle.
alter table public.marsool_partner_assistance
  add column if not exists end_reason text;

create or replace function public.marsool_partner_start_assistance(
  p_assistance_id uuid,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_request public.marsool_delivery_requests%rowtype;
  v_primary_assignment public.marsool_dispatch_assignments%rowtype;
  v_existing public.marsool_partner_assistance_events%rowtype;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_assistance_id is null
     or char_length(trim(coalesce(p_idempotency_key, ''))) not between 8 and 128 then
    raise exception 'Assistance and valid idempotency key are required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for update;
  if not found then raise exception 'Assistance record not found'; end if;
  if v_assistance.selected_partner_user_id is distinct from (select auth.uid()) then
    raise exception 'Only the selected partner may start this assistance'
      using errcode = '42501';
  end if;

  select * into v_existing
  from public.marsool_partner_assistance_events
  where idempotency_key = trim(p_idempotency_key);
  if found then
    if v_existing.assistance_id = p_assistance_id
       and v_existing.actor_user_id = (select auth.uid())
       and v_existing.event_type = 'assistance_started' then
      return jsonb_build_object(
        'assistance_id', p_assistance_id,
        'status', v_assistance.assistance_status,
        'replayed', true
      );
    end if;
    raise exception 'Idempotency key was already used for a different operation';
  end if;

  if v_assistance.assistance_status <> 'accepted'
     or v_assistance.accepted_at is null
     or v_assistance.addresses_revealed_at is null then
    raise exception 'Only an accepted partner with released task details may start assistance';
  end if;

  select * into v_request
  from public.marsool_delivery_requests
  where id = v_assistance.request_id
  for update;
  if not found or v_request.request_status not in ('accepted','picked_up','in_transit') then
    raise exception 'Original request is no longer eligible for partner assistance';
  end if;

  select * into v_primary_assignment
  from public.marsool_dispatch_assignments
  where id = v_assistance.primary_assignment_id
    and request_id = v_assistance.request_id
    and courier_user_id = v_assistance.primary_courier_user_id
    and assignment_status = 'accepted'
  for update;
  if not found then
    raise exception 'Primary courier assignment is no longer active';
  end if;

  update public.marsool_partner_assistance
  set assistance_status = 'active',
      assistance_started_at = now()
  where id = p_assistance_id;

  insert into public.marsool_partner_assistance_events(
    assistance_id, request_id, actor_user_id, event_type,
    previous_status, resulting_status, event_details, idempotency_key
  ) values (
    p_assistance_id, v_assistance.request_id, (select auth.uid()),
    'assistance_started', 'accepted', 'active',
    jsonb_build_object(
      'primary_assignment_id', v_assistance.primary_assignment_id,
      'primary_courier_user_id', v_assistance.primary_courier_user_id
    ),
    trim(p_idempotency_key)
  );

  return jsonb_build_object(
    'assistance_id', p_assistance_id,
    'status', 'active',
    'replayed', false
  );
end;
$function$;

create or replace function public.marsool_partner_end_assistance(
  p_assistance_id uuid,
  p_end_reason text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_existing public.marsool_partner_assistance_events%rowtype;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_assistance_id is null
     or char_length(trim(coalesce(p_end_reason, ''))) not between 5 and 1000
     or char_length(trim(coalesce(p_idempotency_key, ''))) not between 8 and 128 then
    raise exception 'Assistance, end reason, and valid idempotency key are required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for update;
  if not found then raise exception 'Assistance record not found'; end if;
  if v_assistance.selected_partner_user_id is distinct from (select auth.uid()) then
    raise exception 'Only the selected partner may end this assistance'
      using errcode = '42501';
  end if;

  select * into v_existing
  from public.marsool_partner_assistance_events
  where idempotency_key = trim(p_idempotency_key);
  if found then
    if v_existing.assistance_id = p_assistance_id
       and v_existing.actor_user_id = (select auth.uid())
       and v_existing.event_type = 'assistance_ended' then
      return jsonb_build_object(
        'assistance_id', p_assistance_id,
        'status', v_assistance.assistance_status,
        'replayed', true
      );
    end if;
    raise exception 'Idempotency key was already used for a different operation';
  end if;

  if v_assistance.assistance_status <> 'active'
     or v_assistance.assistance_started_at is null then
    raise exception 'Only active assistance may be ended by the partner';
  end if;

  update public.marsool_partner_assistance
  set assistance_status = 'ended',
      assistance_ended_at = now(),
      end_reason = trim(p_end_reason)
  where id = p_assistance_id;

  insert into public.marsool_partner_assistance_events(
    assistance_id, request_id, actor_user_id, event_type,
    previous_status, resulting_status, reason, event_details, idempotency_key
  ) values (
    p_assistance_id, v_assistance.request_id, (select auth.uid()),
    'assistance_ended', 'active', 'ended', trim(p_end_reason),
    jsonb_build_object(
      'primary_courier_user_id', v_assistance.primary_courier_user_id,
      'primary_assignment_id', v_assistance.primary_assignment_id
    ),
    trim(p_idempotency_key)
  );

  return jsonb_build_object(
    'assistance_id', p_assistance_id,
    'status', 'ended',
    'replayed', false
  );
end;
$function$;

revoke all on function public.marsool_partner_start_assistance(uuid,text) from public, anon;
revoke all on function public.marsool_partner_end_assistance(uuid,text,text) from public, anon;
grant execute on function public.marsool_partner_start_assistance(uuid,text) to authenticated;
grant execute on function public.marsool_partner_end_assistance(uuid,text,text) to authenticated;

comment on function public.marsool_partner_start_assistance(uuid,text) is
  'Starts only the accepted partner participation after address release and revalidates the original primary assignment; never changes original delivery status.';
comment on function public.marsool_partner_end_assistance(uuid,text,text) is
  'Ends only the partner participation with a required reason and append-only audit; original delivery ownership and status remain with the primary courier.';
