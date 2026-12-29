-- Keep the invited partner's exact accepted offer visible while customer consent is pending.
-- This RPC returns offer terms only; request addresses remain behind the separate consent-gated RPC.
create or replace function public.marsool_partner_get_compensation_offer(p_assistance_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_partner uuid;
  v_assistance public.marsool_partner_assistance%rowtype;
  v_offer public.marsool_partner_assistance_offers%rowtype;
begin
  v_partner := (select auth.uid());
  if v_partner is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_assistance_id is null then
    raise exception 'Assistance id is required';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id = p_assistance_id
  for share;

  if not found or v_assistance.selected_partner_user_id is distinct from v_partner then
    raise exception 'Only the selected partner may view this compensation offer'
      using errcode = '42501';
  end if;

  if v_assistance.assistance_status not in (
    'offered','accepted','customer_approval_pending','active','ended'
  ) then
    raise exception 'Compensation offer is not available';
  end if;

  select * into v_offer
  from public.marsool_partner_assistance_offers
  where assistance_id = p_assistance_id
    and partner_user_id = v_partner
    and offer_status in ('offered','accepted')
  order by offer_version desc
  limit 1
  for share;

  if not found then
    raise exception 'No available compensation offer for this partner';
  end if;

  return jsonb_build_object(
    'assistance_id', v_offer.assistance_id,
    'offer_id', v_offer.id,
    'offer_version', v_offer.offer_version,
    'amount', v_offer.amount,
    'currency_code', v_offer.currency_code,
    'status', v_offer.offer_status,
    'expires_at', v_offer.expires_at,
    'accepted_at', v_offer.accepted_at,
    'terms', v_offer.terms_snapshot -> 'support_terms'
  );
end;
$function$;

revoke all on function public.marsool_partner_get_compensation_offer(uuid) from public, anon;
grant execute on function public.marsool_partner_get_compensation_offer(uuid) to authenticated;

comment on function public.marsool_partner_get_compensation_offer(uuid) is
  'Returns only the selected partner own compensation offer and terms, including while customer consent is pending; never exposes delivery request snapshots or addresses.';
