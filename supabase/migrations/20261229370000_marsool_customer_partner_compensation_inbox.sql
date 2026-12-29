-- Customer-facing inbox for exact partner compensation decisions.
-- Exposes only the customer's own assistance and the immutable accepted offer terms.
create or replace function public.marsool_customer_get_partner_compensation_inbox()
returns table(
  assistance_id uuid,
  request_id uuid,
  amount numeric,
  currency_code text,
  reason text,
  terms jsonb,
  offer_id uuid,
  offer_version integer,
  consent_status text,
  assistance_status text,
  customer_action_required boolean
)
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_customer uuid := (select auth.uid());
begin
  if v_customer is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  return query
  select
    a.id,
    a.request_id,
    o.amount,
    o.currency_code,
    a.requested_reason,
    o.terms_snapshot->'support_terms',
    o.id,
    o.offer_version,
    a.customer_consent_status,
    a.assistance_status,
    a.customer_consent_status='pending'
  from public.marsool_partner_assistance a
  join public.marsool_delivery_requests r on r.id=a.request_id
  join lateral (
    select x.*
    from public.marsool_partner_assistance_offers x
    where x.assistance_id=a.id
      and x.offer_status='accepted'
      and x.amount=a.agreed_compensation
      and x.currency_code=a.currency_code
      and x.terms_snapshot=a.compensation_snapshot
      and (a.customer_consent_offer_id is null or x.id=a.customer_consent_offer_id)
    order by x.offer_version desc
    limit 1
  ) o on true
  where r.customer_user_id=v_customer
    and a.assistance_status in (
      'customer_approval_pending','accepted','active','ended','customer_declined'
    )
  order by a.created_at desc;
end;
$function$;

revoke all on function public.marsool_customer_get_partner_compensation_inbox() from public,anon;
grant execute on function public.marsool_customer_get_partner_compensation_inbox() to authenticated;

comment on function public.marsool_customer_get_partner_compensation_inbox() is
  'Returns exact accepted partner compensation offers for the authenticated order owner only; never exposes request addresses.';
