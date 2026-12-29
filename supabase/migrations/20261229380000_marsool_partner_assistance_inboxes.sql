-- Read-only, scoped queues for the support team and the selected partner.
-- Neither RPC returns pickup/delivery snapshots or customer contact details.
create or replace function public.marsool_support_get_partner_assistance_queue()
returns table(
  assistance_id uuid,
  request_id uuid,
  primary_courier_user_id uuid,
  requested_reason text,
  assistance_status text,
  selected_partner_user_id uuid,
  created_at timestamptz,
  offer_expires_at timestamptz,
  agreed_compensation numeric,
  currency_code text,
  customer_consent_status text,
  current_offer_id uuid,
  current_offer_version integer,
  current_offer_amount numeric,
  current_offer_status text
)
language plpgsql
stable
security definer
set search_path=''
as $function$
begin
  if (select auth.uid()) is null
    or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool support management permission required' using errcode='42501';
  end if;

  return query
  select a.id,a.request_id,a.primary_courier_user_id,a.requested_reason,
    a.assistance_status,a.selected_partner_user_id,a.created_at,a.offer_expires_at,
    a.agreed_compensation,a.currency_code,a.customer_consent_status,
    o.id,o.offer_version,o.amount,o.offer_status
  from public.marsool_partner_assistance a
  left join lateral (
    select x.id,x.offer_version,x.amount,x.offer_status
    from public.marsool_partner_assistance_offers x
    where x.assistance_id=a.id
    order by x.offer_version desc
    limit 1
  ) o on true
  order by a.created_at desc;
end;
$function$;

create or replace function public.marsool_partner_get_my_assistance_invitations()
returns table(
  assistance_id uuid,
  request_id uuid,
  requested_reason text,
  assistance_status text,
  offer_expires_at timestamptz,
  customer_consent_status text,
  customer_approved_at timestamptz,
  addresses_revealed boolean,
  assistance_started_at timestamptz,
  assistance_ended_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_partner uuid := (select auth.uid());
begin
  if v_partner is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  return query
  select a.id,a.request_id,a.requested_reason,a.assistance_status,
    a.offer_expires_at,a.customer_consent_status,a.customer_approved_at,
    a.addresses_revealed_at is not null,a.assistance_started_at,a.assistance_ended_at
  from public.marsool_partner_assistance a
  where a.selected_partner_user_id=v_partner
    and a.assistance_status in (
      'offered','customer_approval_pending','accepted','active','ended','customer_declined'
    )
  order by a.created_at desc;
end;
$function$;

revoke all on function public.marsool_support_get_partner_assistance_queue() from public,anon;
grant execute on function public.marsool_support_get_partner_assistance_queue() to authenticated;
revoke all on function public.marsool_partner_get_my_assistance_invitations() from public,anon;
grant execute on function public.marsool_partner_get_my_assistance_invitations() to authenticated;

comment on function public.marsool_support_get_partner_assistance_queue() is
  'Support-scoped assistance queue and latest compensation-offer status; excludes addresses.';
comment on function public.marsool_partner_get_my_assistance_invitations() is
  'Returns only the authenticated selected partner assistance invitations and consent state; excludes addresses.';
