-- Read-only settlement eligibility preview. This deliberately does not write the ledger:
-- ledger amount direction/accounting semantics must be approved before posting money.
create or replace function public.marsool_support_preview_partner_settlement(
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
  v_ledger_exists boolean;
  v_settlement_event_exists boolean;
begin
  if (select auth.uid()) is null
     or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required' using errcode='42501';
  end if;
  if p_assistance_id is null then
    raise exception 'Assistance id is required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id=p_assistance_id
  for share;
  if not found then raise exception 'Partner assistance not found'; end if;
  if v_assistance.assistance_status<>'ended'
     or v_assistance.assistance_ended_at is null then
    raise exception 'Partner assistance must be ended before settlement review';
  end if;
  if v_assistance.selected_partner_user_id is null
     or v_assistance.accepted_at is null
     or v_assistance.agreed_compensation is null
     or v_assistance.compensation_snapshot is null then
    raise exception 'Explicit accepted compensation is required before settlement review';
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

  select exists(
    select 1 from public.marsool_finance_ledger
    where source_key='marsool-partner-assistance:'||p_assistance_id::text
  ) into v_ledger_exists;
  select exists(
    select 1 from public.marsool_partner_assistance_events
    where assistance_id=p_assistance_id and event_type='settlement_approved'
  ) into v_settlement_event_exists;

  return jsonb_build_object(
    'assistance_id',p_assistance_id,
    'request_id',v_assistance.request_id,
    'assignment_id',v_assistance.primary_assignment_id,
    'partner_user_id',v_profile.user_id,
    'courier_kind',v_profile.courier_kind,
    'company_contract_id',v_contract_id,
    'offer_id',v_offer.id,
    'offer_version',v_offer.offer_version,
    'amount',v_offer.amount,
    'currency_code',v_offer.currency_code,
    'source_key','marsool-partner-assistance:'||p_assistance_id::text,
    'ledger_entry_exists',v_ledger_exists,
    'settlement_event_exists',v_settlement_event_exists,
    'eligible_for_settlement_review',not v_ledger_exists and not v_settlement_event_exists,
    'ledger_posted',false,
    'note','Preview only. No ledger row or settlement event was written.'
  );
end;
$function$;

revoke all on function public.marsool_support_preview_partner_settlement(uuid) from public,anon;
grant execute on function public.marsool_support_preview_partner_settlement(uuid) to authenticated;
comment on function public.marsool_support_preview_partner_settlement(uuid) is
  'Read-only support preview validating ended assistance and accepted immutable compensation; does not post funds.';
