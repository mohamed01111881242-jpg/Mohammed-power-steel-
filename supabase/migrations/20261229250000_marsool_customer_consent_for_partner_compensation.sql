-- Customer consent is mandatory before a partner can receive addresses or start assistance.
-- The customer, not Maaref or the delivery company, bears the agreed extra compensation.
alter table public.marsool_partner_assistance
  add column if not exists customer_consent_status text not null default 'pending'
    check (customer_consent_status in ('pending','approved','declined')),
  add column if not exists customer_approved_at timestamptz,
  add column if not exists customer_consent_offer_id uuid
    references public.marsool_partner_assistance_offers(id) on delete restrict;

alter table public.marsool_partner_assistance
  drop constraint if exists marsool_partner_assistance_assistance_status_check;
alter table public.marsool_partner_assistance
  add constraint marsool_partner_assistance_assistance_status_check
  check (assistance_status in (
    'requested','offered','accepted','declined','expired','active','ended','cancelled',
    'customer_approval_pending','customer_declined'
  ));

create or replace function public.marsool_partner_respond_compensation_offer(
  p_offer_id uuid,p_offer_version integer,p_accept boolean,p_idempotency_key text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_partner uuid := (select auth.uid());
  a public.marsool_partner_assistance%rowtype;
  o public.marsool_partner_assistance_offers%rowtype;
  e public.marsool_partner_assistance_events%rowtype;
  v_status text;
  v_event text;
begin
  if v_partner is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_offer_id is null or p_offer_version is null or p_offer_version<1 or p_accept is null
    or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Exact offer, version, response and idempotency key are required';
  end if;
  select * into e from public.marsool_partner_assistance_events where idempotency_key=trim(p_idempotency_key);
  if found then
    if e.actor_user_id is distinct from v_partner
      or e.event_type not in ('partner_accepted','partner_declined','offer_expired')
      or e.event_details->>'offer_id' is distinct from p_offer_id::text
      or e.event_details->>'offer_version' is distinct from p_offer_version::text
      or e.event_details->>'requested_accept' is distinct from p_accept::text then
      raise exception 'Idempotency key belongs to another response or offer';
    end if;
    return jsonb_build_object('assistance_id',e.assistance_id,'offer_id',p_offer_id,
      'offer_version',p_offer_version,'status',e.resulting_status,'replayed',true);
  end if;
  select * into o from public.marsool_partner_assistance_offers
    where id=p_offer_id and offer_version=p_offer_version for update;
  if not found or o.partner_user_id is distinct from v_partner then
    raise exception 'Exact offer not found for this partner' using errcode='42501';
  end if;
  select * into a from public.marsool_partner_assistance where id=o.assistance_id for update;
  if not found or a.selected_partner_user_id is distinct from v_partner then
    raise exception 'Only the selected partner may respond' using errcode='42501';
  end if;
  if a.assistance_status<>'offered' or o.offer_status<>'offered' then
    raise exception 'This exact offer is no longer open';
  end if;
  if o.expires_at<=now() then
    update public.marsool_partner_assistance_offers set offer_status='expired' where id=o.id;
    update public.marsool_partner_assistance set assistance_status='expired' where id=a.id;
    insert into public.marsool_partner_assistance_events(
      assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
    ) values(a.id,a.request_id,v_partner,'offer_expired','offered','expired',
      jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'requested_accept',p_accept),trim(p_idempotency_key));
    return jsonb_build_object('assistance_id',a.id,'offer_id',o.id,'status','expired','replayed',false);
  end if;
  v_status:=case when p_accept then 'customer_approval_pending' else 'declined' end;
  v_event:=case when p_accept then 'partner_accepted' else 'partner_declined' end;
  update public.marsool_partner_assistance_offers
    set offer_status=case when p_accept then 'accepted' else 'declined' end,
        accepted_at=case when p_accept then now() else null end where id=o.id;
  update public.marsool_partner_assistance set assistance_status=v_status,
    accepted_at=case when p_accept then now() else null end,
    agreed_compensation=case when p_accept then o.amount else null end,
    currency_code=case when p_accept then o.currency_code else 'EGP' end,
    compensation_snapshot=case when p_accept then o.terms_snapshot else null end,
    customer_consent_status='pending',customer_approved_at=null,customer_consent_offer_id=null,
    addresses_revealed_at=null where id=a.id;
  insert into public.marsool_partner_assistance_events(
    assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
  ) values(a.id,a.request_id,v_partner,v_event,'offered',v_status,
    jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'requested_accept',p_accept,
      'amount',o.amount,'currency_code',o.currency_code,'awaiting_customer_consent',p_accept),trim(p_idempotency_key));
  if p_accept then
    insert into public.marsool_partner_assistance_events(
      assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
    ) values(a.id,a.request_id,v_partner,'compensation_agreed','offered',v_status,
      jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'amount',o.amount,
        'currency_code',o.currency_code,'terms_snapshot',o.terms_snapshot,
        'customer_consent_required',true),trim(p_idempotency_key)||':compensation-agreed');
  end if;
  return jsonb_build_object('assistance_id',a.id,'offer_id',o.id,'offer_version',o.offer_version,
    'status',v_status,'customer_consent_required',p_accept,'replayed',false);
end;
$function$;

create or replace function public.marsool_customer_get_partner_compensation(
  p_assistance_id uuid
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  r public.marsool_delivery_requests%rowtype;
  o public.marsool_partner_assistance_offers%rowtype;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for share;
  if not found then raise exception 'Partner assistance not found'; end if;
  select * into r from public.marsool_delivery_requests where id=a.request_id;
  if not found or r.customer_user_id is distinct from (select auth.uid()) then
    raise exception 'Only the order customer may view this compensation request' using errcode='42501';
  end if;
  if a.assistance_status not in ('customer_approval_pending','accepted','active','ended','customer_declined')
     or a.compensation_snapshot is null or a.agreed_compensation is null then
    raise exception 'No customer compensation decision is pending or recorded';
  end if;
  select * into o from public.marsool_partner_assistance_offers
    where id=a.customer_consent_offer_id
       or (assistance_id=a.id and offer_status='accepted')
    order by offer_version desc limit 1;
  if not found or o.id is distinct from coalesce(a.customer_consent_offer_id,o.id)
     or o.amount is distinct from a.agreed_compensation
     or o.terms_snapshot is distinct from a.compensation_snapshot then
    raise exception 'Accepted compensation terms do not match the customer disclosure';
  end if;
  return jsonb_build_object('assistance_id',a.id,'request_id',a.request_id,
    'amount',o.amount,'currency_code',o.currency_code,'reason',a.requested_reason,
    'terms',o.terms_snapshot->'support_terms','offer_id',o.id,'offer_version',o.offer_version,
    'consent_status',a.customer_consent_status,'approved_at',a.customer_approved_at,
    'customer_action_required',a.customer_consent_status='pending',
    'addresses_shared_with_partner',a.addresses_revealed_at is not null);
end;
$function$;

create or replace function public.marsool_customer_respond_partner_compensation(
  p_assistance_id uuid,p_offer_id uuid,p_offer_version integer,p_approve boolean,p_idempotency_key text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  r public.marsool_delivery_requests%rowtype;
  o public.marsool_partner_assistance_offers%rowtype;
  e public.marsool_partner_assistance_events%rowtype;
  v_customer uuid := (select auth.uid());
  v_status text;
  v_event text;
begin
  if v_customer is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_assistance_id is null or p_offer_id is null or p_offer_version is null
     or p_offer_version<1 or p_approve is null
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Assistance, exact offer version, decision and idempotency key are required';
  end if;
  select * into e from public.marsool_partner_assistance_events where idempotency_key=trim(p_idempotency_key);
  if found then
    if e.actor_user_id is distinct from v_customer or e.assistance_id is distinct from p_assistance_id
       or e.event_type not in ('customer_compensation_approved','customer_compensation_declined')
       or e.event_details->>'offer_id' is distinct from p_offer_id::text
       or e.event_details->>'offer_version' is distinct from p_offer_version::text then
      raise exception 'Idempotency key belongs to another customer decision';
    end if;
    return jsonb_build_object('assistance_id',p_assistance_id,'status',e.resulting_status,'replayed',true);
  end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
  if not found then raise exception 'Partner assistance not found'; end if;
  select * into r from public.marsool_delivery_requests where id=a.request_id for update;
  if not found or r.customer_user_id is distinct from v_customer then
    raise exception 'Only the order customer may decide' using errcode='42501';
  end if;
  select * into o from public.marsool_partner_assistance_offers
    where id=p_offer_id and assistance_id=a.id and offer_version=p_offer_version for share;
  if not found or o.offer_status<>'accepted' or o.amount is distinct from a.agreed_compensation
     or o.terms_snapshot is distinct from a.compensation_snapshot then
    raise exception 'Exact partner-accepted compensation offer is required';
  end if;
  if a.assistance_status<>'customer_approval_pending'
     or a.customer_consent_status<>'pending' or a.accepted_at is null then
    raise exception 'Customer decision is no longer pending';
  end if;
  v_status:=case when p_approve then 'accepted' else 'customer_declined' end;
  v_event:=case when p_approve then 'customer_compensation_approved' else 'customer_compensation_declined' end;
  update public.marsool_partner_assistance set
    assistance_status=v_status,
    customer_consent_status=case when p_approve then 'approved' else 'declined' end,
    customer_approved_at=case when p_approve then now() else null end,
    customer_consent_offer_id=o.id
    where id=a.id;
  insert into public.marsool_partner_assistance_events(
    assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,
    reason,event_details,idempotency_key
  ) values(a.id,a.request_id,v_customer,v_event,'customer_approval_pending',v_status,
    case when p_approve then 'Customer explicitly approved partner compensation' else 'Customer declined partner compensation' end,
    jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'amount',o.amount,
      'currency_code',o.currency_code,'customer_consent',p_approve,
      'payer','customer','reason',a.requested_reason),trim(p_idempotency_key));
  return jsonb_build_object('assistance_id',a.id,'status',v_status,
    'customer_consent_status',case when p_approve then 'approved' else 'declined' end,
    'addresses_available_to_partner',false,'replayed',false);
end;
$function$;

create or replace function public.marsool_partner_get_assistance_addresses(p_assistance_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  r public.marsool_delivery_requests%rowtype;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
  if not found or a.selected_partner_user_id is distinct from (select auth.uid())
     or a.assistance_status not in ('accepted','active')
     or a.accepted_at is null or a.customer_consent_status<>'approved'
     or a.customer_approved_at is null or a.customer_consent_offer_id is null then
    raise exception 'Addresses require both partner acceptance and explicit customer approval'
      using errcode='42501';
  end if;
  select * into r from public.marsool_delivery_requests where id=a.request_id;
  if not found then raise exception 'Original request not found'; end if;
  if a.addresses_revealed_at is null then
    update public.marsool_partner_assistance set addresses_revealed_at=now() where id=a.id;
    insert into public.marsool_partner_assistance_events(
      assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,idempotency_key
    ) values(a.id,a.request_id,(select auth.uid()),'addresses_revealed',a.assistance_status,
      a.assistance_status,'marsool-addresses-revealed:'||a.id::text);
  end if;
  return jsonb_build_object('request_id',r.id,'origin',r.origin_snapshot,
    'destination',r.destination_snapshot,'shipment_details',r.shipment_details);
end;
$function$;

create or replace function public.marsool_partner_start_assistance(p_assistance_id uuid,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  r public.marsool_delivery_requests%rowtype;
  primary_a public.marsool_dispatch_assignments%rowtype;
  e public.marsool_partner_assistance_events%rowtype;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_assistance_id is null or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Assistance and idempotency key are required';
  end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
  if not found or a.selected_partner_user_id is distinct from (select auth.uid()) then
    raise exception 'Only selected partner may start assistance' using errcode='42501';
  end if;
  select * into e from public.marsool_partner_assistance_events where idempotency_key=trim(p_idempotency_key);
  if found then
    if e.assistance_id=a.id and e.actor_user_id=(select auth.uid()) and e.event_type='assistance_started' then
      return jsonb_build_object('assistance_id',a.id,'status',a.assistance_status,'replayed',true);
    end if;
    raise exception 'Idempotency key belongs to another operation';
  end if;
  if a.assistance_status<>'accepted' or a.accepted_at is null
     or a.addresses_revealed_at is null or a.customer_consent_status<>'approved'
     or a.customer_approved_at is null then
    raise exception 'Partner start requires customer-approved compensation and released task details';
  end if;
  select * into r from public.marsool_delivery_requests where id=a.request_id for update;
  if not found or r.request_status not in ('accepted','picked_up','in_transit') then
    raise exception 'Original request is no longer eligible';
  end if;
  select * into primary_a from public.marsool_dispatch_assignments
    where id=a.primary_assignment_id and request_id=a.request_id
      and courier_user_id=a.primary_courier_user_id and assignment_status='accepted' for update;
  if not found then raise exception 'Primary courier assignment is no longer active'; end if;
  update public.marsool_partner_assistance set assistance_status='active',assistance_started_at=now() where id=a.id;
  insert into public.marsool_partner_assistance_events(
    assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
  ) values(a.id,a.request_id,(select auth.uid()),'assistance_started','accepted','active',
    jsonb_build_object('primary_assignment_id',a.primary_assignment_id,'primary_courier_user_id',a.primary_courier_user_id),
    trim(p_idempotency_key));
  return jsonb_build_object('assistance_id',a.id,'status','active','replayed',false);
end;
$function$;

-- Settlement is impossible unless the exact accepted offer was approved by the customer.
create or replace function public.marsool_support_preview_partner_settlement(p_assistance_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  o public.marsool_partner_assistance_offers%rowtype;
  p public.marsool_courier_profiles%rowtype;
  contract_id uuid;
  contract_count integer;
  ledger_exists boolean;
  audit_exists boolean;
begin
  if (select auth.uid()) is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required' using errcode='42501';
  end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for share;
  if not found or a.assistance_status<>'ended' or a.assistance_ended_at is null then
    raise exception 'Partner assistance must be ended before settlement review';
  end if;
  if a.customer_consent_status<>'approved' or a.customer_approved_at is null
     or a.customer_consent_offer_id is null then
    raise exception 'Customer-approved compensation is required before settlement';
  end if;
  if a.selected_partner_user_id is null or a.accepted_at is null or a.agreed_compensation is null
     or a.compensation_snapshot is null then raise exception 'Explicit accepted compensation is required'; end if;
  select * into p from public.marsool_courier_profiles where user_id=a.selected_partner_user_id for share;
  if not found or p.approval_status<>'approved' or p.account_status<>'active' then raise exception 'Partner profile not eligible'; end if;
  select * into o from public.marsool_partner_assistance_offers where id=a.customer_consent_offer_id
    and assistance_id=a.id and partner_user_id=a.selected_partner_user_id and offer_status='accepted'
    and amount=a.agreed_compensation and currency_code=a.currency_code and terms_snapshot=a.compensation_snapshot for share;
  if not found then raise exception 'Customer-approved immutable offer does not match'; end if;
  if p.courier_kind='company' then
    select count(*),(array_agg(m.contract_id))[1] into contract_count,contract_id
    from public.marsool_company_courier_memberships m join public.marsool_company_contracts c on c.id=m.contract_id
    where m.courier_user_id=p.user_id and m.membership_status='active' and c.contract_status='active'
      and (c.starts_at is null or c.starts_at<=now()) and (c.ends_at is null or c.ends_at>now());
    if contract_count<>1 then raise exception 'Company partner must have exactly one active contract'; end if;
  elsif p.courier_kind<>'freelance' then raise exception 'Unsupported courier kind'; end if;
  select exists(select 1 from public.marsool_finance_ledger where source_key='marsool-partner-assistance:'||p_assistance_id::text) into ledger_exists;
  select exists(select 1 from public.marsool_partner_assistance_events where assistance_id=p_assistance_id and event_type='settlement_approved') into audit_exists;
  return jsonb_build_object('assistance_id',a.id,'request_id',a.request_id,'partner_user_id',p.user_id,
    'courier_kind',p.courier_kind,'company_contract_id',contract_id,'offer_id',o.id,'offer_version',o.offer_version,
    'amount',o.amount,'currency_code',o.currency_code,'payer','customer',
    'customer_consent_status',a.customer_consent_status,'ledger_entry_exists',ledger_exists,
    'settlement_event_exists',audit_exists,'eligible_for_settlement_review',not ledger_exists and not audit_exists,
    'ledger_posted',false,'note','Read-only preview; customer-approved compensation only.');
end;
$function$;

create or replace function public.marsool_support_approve_partner_payable(p_assistance_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  a public.marsool_partner_assistance%rowtype;
  o public.marsool_partner_assistance_offers%rowtype;
  p public.marsool_courier_profiles%rowtype;
  contract_id uuid;
  contract_count integer;
  actor uuid := (select auth.uid());
  source_key text;
  event_key text;
  existing public.marsool_finance_ledger%rowtype;
  entry_id uuid;
begin
  if actor is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required' using errcode='42501';
  end if;
  select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
  if not found then raise exception 'Partner assistance not found'; end if;
  source_key:='marsool-partner-assistance:'||p_assistance_id::text;
  event_key:='marsool-partner-assistance-settlement:'||p_assistance_id::text;
  select * into existing from public.marsool_finance_ledger where source_key=source_key;
  if found then
    if a.customer_consent_status<>'approved' or a.customer_approved_at is null
      or a.customer_consent_offer_id is null
      or existing.terms_snapshot->>'payer'<>'customer'
      or existing.entry_kind<>'partner_compensation_payable'
      or existing.courier_user_id is distinct from a.selected_partner_user_id
      or existing.amount is distinct from a.agreed_compensation
      or existing.currency_code is distinct from a.currency_code
      or not exists(select 1 from public.marsool_partner_assistance_events
        where assistance_id=p_assistance_id and event_type='settlement_approved'
          and idempotency_key=event_key and event_details->>'payer'='customer') then
      raise exception 'Existing payable does not match customer-approved terms and audit';
    end if;
    return jsonb_build_object('assistance_id',a.id,'ledger_entry_id',existing.id,'amount',existing.amount,
      'currency_code',existing.currency_code,'entry_kind',existing.entry_kind,'payable_status','unpaid',
      'payer','customer','cash_paid',false,'replayed',true);
  end if;
  if a.assistance_status<>'ended' or a.assistance_ended_at is null
     or a.customer_consent_status<>'approved' or a.customer_approved_at is null
     or a.customer_consent_offer_id is null then
    raise exception 'Ended assistance and explicit customer approval are required';
  end if;
  select * into p from public.marsool_courier_profiles where user_id=a.selected_partner_user_id for share;
  if not found or p.approval_status<>'approved' or p.account_status<>'active' then raise exception 'Partner profile not eligible'; end if;
  select * into o from public.marsool_partner_assistance_offers where id=a.customer_consent_offer_id
    and assistance_id=a.id and partner_user_id=a.selected_partner_user_id and offer_status='accepted'
    and amount=a.agreed_compensation and currency_code=a.currency_code and terms_snapshot=a.compensation_snapshot for share;
  if not found then raise exception 'Customer-approved offer snapshot mismatch'; end if;
  if p.courier_kind='company' then
    select count(*),(array_agg(m.contract_id))[1] into contract_count,contract_id
    from public.marsool_company_courier_memberships m join public.marsool_company_contracts c on c.id=m.contract_id
    where m.courier_user_id=p.user_id and m.membership_status='active' and c.contract_status='active'
      and (c.starts_at is null or c.starts_at<=now()) and (c.ends_at is null or c.ends_at>now());
    if contract_count<>1 then raise exception 'Company partner must have exactly one active contract'; end if;
  elsif p.courier_kind<>'freelance' then raise exception 'Unsupported courier kind'; end if;
  insert into public.marsool_finance_ledger(request_id,assignment_id,courier_user_id,company_contract_id,
    courier_kind,entry_kind,amount,currency_code,source_key,terms_snapshot)
  values(a.request_id,null,a.selected_partner_user_id,contract_id,p.courier_kind,'partner_compensation_payable',
    a.agreed_compensation,a.currency_code,source_key,
    jsonb_build_object('accounting_convention','positive_amount_is_payable_obligation','payable_status','unpaid',
      'cash_paid',false,'payer','customer','customer_consent_offer_id',o.id,'assistance_id',a.id,
      'offer_version',o.offer_version,'accepted_offer_terms',o.terms_snapshot,'company_contract_id',contract_id))
  returning id into entry_id;
  insert into public.marsool_partner_assistance_events(assistance_id,request_id,actor_user_id,event_type,
    previous_status,resulting_status,reason,event_details,idempotency_key)
  values(a.id,a.request_id,actor,'settlement_approved','ended','ended','Customer-approved partner compensation payable',
    jsonb_build_object('ledger_entry_id',entry_id,'entry_kind','partner_compensation_payable',
      'amount',a.agreed_compensation,'currency_code',a.currency_code,'payer','customer',
      'customer_consent_offer_id',o.id,'payable_status','unpaid','cash_paid',false,
      'offer_id',o.id,'offer_version',o.offer_version),event_key);
  return jsonb_build_object('assistance_id',a.id,'ledger_entry_id',entry_id,'amount',a.agreed_compensation,
    'currency_code',a.currency_code,'entry_kind','partner_compensation_payable','payable_status','unpaid',
    'payer','customer','cash_paid',false,'replayed',false);
end;
$function$;

revoke all on function public.marsool_customer_get_partner_compensation(uuid) from public,anon;
revoke all on function public.marsool_customer_respond_partner_compensation(uuid,uuid,integer,boolean,text) from public,anon;
grant execute on function public.marsool_customer_get_partner_compensation(uuid) to authenticated;
grant execute on function public.marsool_customer_respond_partner_compensation(uuid,uuid,integer,boolean,text) to authenticated;
revoke all on function public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text) from public,anon;
grant execute on function public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text) to authenticated;
revoke all on function public.marsool_partner_get_assistance_addresses(uuid) from public,anon;
grant execute on function public.marsool_partner_get_assistance_addresses(uuid) to authenticated;
revoke all on function public.marsool_partner_start_assistance(uuid,text) from public,anon;
grant execute on function public.marsool_partner_start_assistance(uuid,text) to authenticated;
revoke all on function public.marsool_support_preview_partner_settlement(uuid) from public,anon;
grant execute on function public.marsool_support_preview_partner_settlement(uuid) to authenticated;
revoke all on function public.marsool_support_approve_partner_payable(uuid) from public,anon;
grant execute on function public.marsool_support_approve_partner_payable(uuid) to authenticated;
