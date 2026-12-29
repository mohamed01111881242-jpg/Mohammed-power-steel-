-- Marsool partner assistance lifecycle: primary request, support offer, partner response,
-- and address release only after an authenticated acceptance.
-- All writes are transactional SECURITY DEFINER RPCs; tables remain inaccessible directly.

create or replace function public.marsool_request_partner_assistance(
  p_request_id uuid,
  p_reason text,
  p_idempotency_key text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.marsool_delivery_requests%rowtype;
  v_assignment public.marsool_dispatch_assignments%rowtype;
  v_assistance_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_request_id is null
     or char_length(trim(coalesce(p_reason, ''))) not between 5 and 1000
     or char_length(trim(coalesce(p_idempotency_key, ''))) not between 8 and 128 then
    raise exception 'Request, reason, and valid idempotency key are required';
  end if;

  select * into v_request
  from public.marsool_delivery_requests
  where id = p_request_id
  for update;
  if not found then raise exception 'Marsool request not found'; end if;
  if v_request.request_status not in ('accepted','picked_up','in_transit') then
    raise exception 'Partner assistance is available only after courier acceptance and before delivery';
  end if;

  select * into v_assignment
  from public.marsool_dispatch_assignments
  where request_id = p_request_id
    and courier_user_id = (select auth.uid())
    and assignment_status = 'accepted'
  order by responded_at desc nulls last, created_at desc
  limit 1
  for update;
  if not found then
    raise exception 'Only the currently accepted primary courier may request assistance'
      using errcode = '42501';
  end if;

  insert into public.marsool_partner_assistance(
    request_id, primary_assignment_id, primary_courier_user_id,
    requested_reason, assistance_status, idempotency_key
  ) values (
    p_request_id, v_assignment.id, (select auth.uid()),
    trim(p_reason), 'requested', trim(p_idempotency_key)
  )
  on conflict (idempotency_key) do nothing
  returning id into v_assistance_id;

  if v_assistance_id is null then
    select id into v_assistance_id
    from public.marsool_partner_assistance
    where idempotency_key = trim(p_idempotency_key)
      and request_id = p_request_id
      and primary_courier_user_id = (select auth.uid());
    if v_assistance_id is null then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
    return v_assistance_id;
  end if;

  insert into public.marsool_partner_assistance_events(
    assistance_id, request_id, actor_user_id, event_type,
    resulting_status, reason, event_details, idempotency_key
  ) values (
    v_assistance_id, p_request_id, (select auth.uid()), 'primary_requested',
    'requested', trim(p_reason), jsonb_build_object('primary_assignment_id', v_assignment.id),
    trim(p_idempotency_key) || ':requested'
  );
  return v_assistance_id;
end;
$function$;

create or replace function public.marsool_support_offer_partner(
  p_assistance_id uuid,
  p_partner_user_id uuid,
  p_offer_expires_at timestamptz,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_profile public.marsool_courier_profiles%rowtype;
  v_contract_id uuid;
begin
  if (select auth.uid()) is null
     or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required'
      using errcode = '42501';
  end if;
  if p_assistance_id is null or p_partner_user_id is null
     or p_offer_expires_at is null or p_offer_expires_at <= now()
     or char_length(trim(coalesce(p_idempotency_key, ''))) not between 8 and 128 then
    raise exception 'Assistance, eligible partner, future expiry, and idempotency key are required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for update;
  if not found then raise exception 'Assistance request not found'; end if;
  if v_assistance.assistance_status not in ('requested','declined','expired') then
    raise exception 'Assistance request is not available for a new offer';
  end if;
  if p_partner_user_id = v_assistance.primary_courier_user_id then
    raise exception 'The primary courier cannot be their own partner';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id = p_partner_user_id
  for share;
  if not found or v_profile.approval_status <> 'approved'
     or v_profile.account_status <> 'active' then
    raise exception 'Selected partner is not an approved active Marsool courier';
  end if;

  if v_profile.courier_kind = 'company' then
    select m.contract_id into v_contract_id
    from public.marsool_company_courier_memberships m
    join public.marsool_company_contracts c on c.id = m.contract_id
    where m.courier_user_id = p_partner_user_id
      and m.membership_status = 'active'
      and c.contract_status = 'active'
      and (c.starts_at is null or c.starts_at <= now())
      and (c.ends_at is null or c.ends_at > now())
    order by c.starts_at desc nulls last
    limit 1;
    if v_contract_id is null then
      raise exception 'Company courier has no active Marsool contract membership';
    end if;
  end if;

  if exists (
    select 1 from public.marsool_dispatch_assignments a
    where a.request_id = v_assistance.request_id
      and a.courier_user_id = p_partner_user_id
      and a.assignment_status = 'accepted'
  ) then
    raise exception 'Selected courier is already assigned to this request';
  end if;

  update public.marsool_partner_assistance
  set assistance_status = 'offered',
      selected_partner_user_id = p_partner_user_id,
      selected_by_support_user_id = (select auth.uid()),
      offered_at = now(),
      offer_expires_at = p_offer_expires_at,
      accepted_at = null,
      addresses_revealed_at = null,
      assistance_started_at = null,
      assistance_ended_at = null
  where id = p_assistance_id;

  insert into public.marsool_partner_assistance_events(
    assistance_id, request_id, actor_user_id, event_type,
    previous_status, resulting_status, event_details, idempotency_key
  ) values (
    p_assistance_id, v_assistance.request_id, (select auth.uid()),
    'support_selected_partner', v_assistance.assistance_status, 'offered',
    jsonb_build_object('partner_user_id', p_partner_user_id, 'offer_expires_at', p_offer_expires_at),
    trim(p_idempotency_key) || ':selected'
  ), (
    p_assistance_id, v_assistance.request_id, (select auth.uid()),
    'offer_sent', v_assistance.assistance_status, 'offered',
    jsonb_build_object('partner_user_id', p_partner_user_id, 'offer_expires_at', p_offer_expires_at),
    trim(p_idempotency_key) || ':offered'
  );

  return jsonb_build_object(
    'assistance_id', p_assistance_id,
    'status', 'offered',
    'partner_user_id', p_partner_user_id,
    'offer_expires_at', p_offer_expires_at
  );
end;
$function$;

create or replace function public.marsool_partner_respond_assistance(
  p_assistance_id uuid,
  p_accept boolean,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_new_status text;
  v_event text;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_assistance_id is null or p_accept is null
     or char_length(trim(coalesce(p_idempotency_key, ''))) not between 8 and 128 then
    raise exception 'Assistance, response, and idempotency key are required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for update;
  if not found then raise exception 'Assistance offer not found'; end if;
  if v_assistance.selected_partner_user_id is distinct from (select auth.uid()) then
    raise exception 'Only the invited partner may respond to this offer'
      using errcode = '42501';
  end if;
  if v_assistance.assistance_status <> 'offered' then
    raise exception 'This assistance offer is no longer open';
  end if;

  if v_assistance.offer_expires_at <= now() then
    update public.marsool_partner_assistance
    set assistance_status = 'expired'
    where id = p_assistance_id;
    insert into public.marsool_partner_assistance_events(
      assistance_id, request_id, actor_user_id, event_type,
      previous_status, resulting_status, idempotency_key
    ) values (
      p_assistance_id, v_assistance.request_id, (select auth.uid()),
      'offer_expired', 'offered', 'expired', trim(p_idempotency_key) || ':expired'
    );
    return jsonb_build_object('assistance_id', p_assistance_id, 'status', 'expired');
  end if;

  v_new_status := case when p_accept then 'accepted' else 'declined' end;
  v_event := case when p_accept then 'partner_accepted' else 'partner_declined' end;

  update public.marsool_partner_assistance
  set assistance_status = v_new_status,
      accepted_at = case when p_accept then now() else null end
  where id = p_assistance_id;

  insert into public.marsool_partner_assistance_events(
    assistance_id, request_id, actor_user_id, event_type,
    previous_status, resulting_status, idempotency_key
  ) values (
    p_assistance_id, v_assistance.request_id, (select auth.uid()),
    v_event, 'offered', v_new_status, trim(p_idempotency_key)
  );

  return jsonb_build_object('assistance_id', p_assistance_id, 'status', v_new_status);
end;
$function$;

create or replace function public.marsool_partner_get_assistance_addresses(
  p_assistance_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_request public.marsool_delivery_requests%rowtype;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for update;
  if not found then raise exception 'Assistance record not found'; end if;
  if v_assistance.selected_partner_user_id is distinct from (select auth.uid())
     or v_assistance.assistance_status not in ('accepted','active')
     or v_assistance.accepted_at is null then
    raise exception 'Pickup and delivery addresses are available only to the accepted partner'
      using errcode = '42501';
  end if;

  select * into v_request
  from public.marsool_delivery_requests
  where id = v_assistance.request_id;
  if not found then raise exception 'Original Marsool request not found'; end if;

  if v_assistance.addresses_revealed_at is null then
    update public.marsool_partner_assistance
    set addresses_revealed_at = now()
    where id = p_assistance_id;
    insert into public.marsool_partner_assistance_events(
      assistance_id, request_id, actor_user_id, event_type,
      previous_status, resulting_status, idempotency_key
    ) values (
      p_assistance_id, v_assistance.request_id, (select auth.uid()),
      'addresses_revealed', v_assistance.assistance_status,
      v_assistance.assistance_status,
      'marsool-addresses-revealed:' || p_assistance_id::text
    );
  end if;

  return jsonb_build_object(
    'request_id', v_request.id,
    'origin', v_request.origin_snapshot,
    'destination', v_request.destination_snapshot,
    'shipment_details', v_request.shipment_details
  );
end;
$function$;

revoke all on function public.marsool_request_partner_assistance(uuid,text,text) from public, anon;
revoke all on function public.marsool_support_offer_partner(uuid,uuid,timestamptz,text) from public, anon;
revoke all on function public.marsool_partner_respond_assistance(uuid,boolean,text) from public, anon;
revoke all on function public.marsool_partner_get_assistance_addresses(uuid) from public, anon;

grant execute on function public.marsool_request_partner_assistance(uuid,text,text) to authenticated;
grant execute on function public.marsool_support_offer_partner(uuid,uuid,timestamptz,text) to authenticated;
grant execute on function public.marsool_partner_respond_assistance(uuid,boolean,text) to authenticated;
grant execute on function public.marsool_partner_get_assistance_addresses(uuid) to authenticated;

comment on function public.marsool_partner_get_assistance_addresses(uuid) is
  'Releases original pickup and delivery snapshots only to the selected partner after an accepted offer; records first disclosure in the append-only audit stream.';
