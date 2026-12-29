-- Approve the partner's compensation as a positive payable obligation.
-- This is NOT a cash payout. The amount is positive by convention; entry_kind
-- carries its accounting meaning. Cash disbursement requires a separate proof-backed flow.
create or replace function public.marsool_support_approve_partner_payable(
  p_assistance_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assistance public.marsool_partner_assistance%rowtype;
  v_profile public.marsool_courier_profiles%rowtype;
  v_offer public.marsool_partner_assistance_offers%rowtype;
  v_contract_id uuid;
  v_contract_count integer;
  v_actor uuid := (select auth.uid());
  v_source_key text;
  v_event_key text;
  v_existing public.marsool_finance_ledger%rowtype;
  v_entry_id uuid;
begin
  if v_actor is null
     or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required' using errcode='42501';
  end if;
  if p_assistance_id is null then
    raise exception 'Assistance id is required';
  end if;

  -- Serialize approvals for this assistance before checking idempotency.
  select * into v_assistance
  from public.marsool_partner_assistance
  where id=p_assistance_id
  for update;
  if not found then raise exception 'Partner assistance not found'; end if;

  v_source_key := 'marsool-partner-assistance:'||p_assistance_id::text;
  v_event_key := 'marsool-partner-assistance-settlement:'||p_assistance_id::text;

  select * into v_existing
  from public.marsool_finance_ledger
  where source_key=v_source_key;
  if found then
    if v_existing.entry_kind<>'partner_compensation_payable'
       or v_existing.courier_user_id is distinct from v_assistance.selected_partner_user_id
       or v_existing.amount is distinct from v_assistance.agreed_compensation
       or v_existing.currency_code is distinct from v_assistance.currency_code then
      raise exception 'Existing settlement source key has conflicting financial terms';
    end if;
    if not exists (
      select 1 from public.marsool_partner_assistance_events
      where assistance_id=p_assistance_id
        and event_type='settlement_approved'
        and idempotency_key=v_event_key
    ) then
      raise exception 'Payable exists without its matching approval audit event';
    end if;
    return jsonb_build_object(
      'assistance_id',p_assistance_id,
      'primary_assignment_id',v_assistance.primary_assignment_id,
      'ledger_entry_id',v_existing.id,
      'amount',v_existing.amount,
      'currency_code',v_existing.currency_code,
      'entry_kind',v_existing.entry_kind,
      'payable_status','unpaid',
      'replayed',true,
      'cash_paid',false
    );
  end if;

  if v_assistance.assistance_status<>'ended'
     or v_assistance.assistance_ended_at is null then
    raise exception 'Partner assistance must be ended before payable approval';
  end if;
  if v_assistance.selected_partner_user_id is null
     or v_assistance.accepted_at is null
     or v_assistance.agreed_compensation is null
     or v_assistance.agreed_compensation<0
     or v_assistance.compensation_snapshot is null then
    raise exception 'Explicit accepted non-negative compensation is required';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id=v_assistance.selected_partner_user_id
  for share;
  if not found or v_profile.approval_status<>'approved'
     or v_profile.account_status<>'active' then
    raise exception 'Partner courier profile is not currently eligible';
  end if;

  select * into v_offer
  from public.marsool_partner_assistance_offers
  where assistance_id=p_assistance_id
    and partner_user_id=v_assistance.selected_partner_user_id
    and offer_status='accepted'
    and amount=v_assistance.agreed_compensation
    and currency_code=v_assistance.currency_code
    and terms_snapshot=v_assistance.compensation_snapshot
  order by offer_version desc
  limit 1
  for share;
  if not found then
    raise exception 'Accepted immutable offer does not match agreed compensation snapshot';
  end if;

  if v_profile.courier_kind='company' then
    select count(*),(array_agg(m.contract_id))[1]
      into v_contract_count,v_contract_id
    from public.marsool_company_courier_memberships m
    join public.marsool_company_contracts c on c.id=m.contract_id
    where m.courier_user_id=v_profile.user_id
      and m.membership_status='active'
      and c.contract_status='active'
      and (c.starts_at is null or c.starts_at<=now())
      and (c.ends_at is null or c.ends_at>now());
    if v_contract_count<>1 then
      raise exception 'Company partner must have exactly one effective active Marsool contract';
    end if;
  elsif v_profile.courier_kind<>'freelance' then
    raise exception 'Unsupported Marsool courier kind';
  end if;

  insert into public.marsool_finance_ledger(
    request_id,assignment_id,courier_user_id,company_contract_id,
    courier_kind,entry_kind,amount,currency_code,source_key,terms_snapshot
  ) values (
    v_assistance.request_id,null,
    v_assistance.selected_partner_user_id,v_contract_id,
    v_profile.courier_kind,'partner_compensation_payable',
    v_assistance.agreed_compensation,v_assistance.currency_code,
    v_source_key,
    jsonb_build_object(
      'accounting_convention','positive_amount_is_payable_obligation',
      'payable_status','unpaid',
      'cash_paid',false,
      'assistance_id',p_assistance_id,
      'offer_id',v_offer.id,
      'offer_version',v_offer.offer_version,
      'accepted_offer_terms',v_offer.terms_snapshot,
      'company_contract_id',v_contract_id
    )
  ) returning id into v_entry_id;

  insert into public.marsool_partner_assistance_events(
    assistance_id,request_id,actor_user_id,event_type,
    previous_status,resulting_status,reason,event_details,idempotency_key
  ) values (
    p_assistance_id,v_assistance.request_id,v_actor,'settlement_approved',
    'ended','ended','Support approved partner compensation payable',
    jsonb_build_object(
      'ledger_entry_id',v_entry_id,
      'entry_kind','partner_compensation_payable',
      'amount',v_assistance.agreed_compensation,
      'currency_code',v_assistance.currency_code,
      'accounting_convention','positive_amount_is_payable_obligation',
      'payable_status','unpaid',
      'cash_paid',false,
      'offer_id',v_offer.id,
      'offer_version',v_offer.offer_version
    ),
    v_event_key
  );

  return jsonb_build_object(
    'assistance_id',p_assistance_id,
    'ledger_entry_id',v_entry_id,
    'amount',v_assistance.agreed_compensation,
    'currency_code',v_assistance.currency_code,
    'entry_kind','partner_compensation_payable',
    'payable_status','unpaid',
    'replayed',false,
    'cash_paid',false
  );
end;
$function$;

revoke all on function public.marsool_support_approve_partner_payable(uuid) from public,anon;
grant execute on function public.marsool_support_approve_partner_payable(uuid) to authenticated;
comment on function public.marsool_support_approve_partner_payable(uuid) is
  'Atomically records an approved partner compensation payable and append-only audit event. It does not execute or assert cash payment.';
