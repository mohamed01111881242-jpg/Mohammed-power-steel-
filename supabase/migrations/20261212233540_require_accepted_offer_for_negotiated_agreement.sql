-- A binding agreement may be proposed or approved only after the customer
-- accepts the corresponding offer and the request moves to in_progress.
create or replace function public.propose_negotiated_agreement(p_session_id uuid,p_final_terms jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement public.deal_agreements%rowtype;
  v_is_customer boolean;
  v_is_provider boolean;
  v_price numeric;
  v_days numeric;
  v_offer_status text;
  v_request_status text;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  if p_final_terms is null or jsonb_typeof(p_final_terms) <> 'object' then raise exception 'Final terms must be a JSON object'; end if;
  if jsonb_typeof(p_final_terms->'price_egp') is distinct from 'number' then raise exception 'A numeric final price is required'; end if;
  v_price := (p_final_terms->>'price_egp')::numeric;
  if v_price <= 0 or v_price > 1000000000 then raise exception 'Final price is outside the allowed range'; end if;
  if jsonb_typeof(p_final_terms->'scope') is distinct from 'string'
     or length(btrim(p_final_terms->>'scope')) < 5
     or length(p_final_terms->>'scope') > 5000 then raise exception 'A clear scope and specification is required'; end if;
  if jsonb_typeof(p_final_terms->'payment_terms') is distinct from 'string'
     or length(btrim(p_final_terms->>'payment_terms')) < 2
     or length(p_final_terms->>'payment_terms') > 2000 then raise exception 'Payment terms are required'; end if;
  if jsonb_typeof(p_final_terms->'warranty') is distinct from 'string'
     or length(btrim(p_final_terms->>'warranty')) < 2
     or length(p_final_terms->>'warranty') > 2000 then raise exception 'Warranty terms must be stated, including if there is no warranty'; end if;
  if p_final_terms ? 'execution_days' and p_final_terms->'execution_days' <> 'null'::jsonb then
    if jsonb_typeof(p_final_terms->'execution_days') is distinct from 'number' then raise exception 'Execution days must be a whole number or null'; end if;
    v_days := (p_final_terms->>'execution_days')::numeric;
    if v_days <> trunc(v_days) or v_days < 1 or v_days > 3650 then raise exception 'Execution days must be between 1 and 3650'; end if;
  end if;

  select * into v_session from public.negotiation_sessions where id=p_session_id for update;
  if not found then raise exception 'Negotiation session not found'; end if;
  v_is_customer := private.has_org_role(v_session.customer_organization_id,array['owner','admin','manager']);
  v_is_provider := private.has_org_role(v_session.provider_organization_id,array['owner','admin','manager']);
  if v_is_customer and v_is_provider then raise exception 'One user cannot represent both parties'; end if;
  if not v_is_provider then raise exception 'Only an authorized provider representative can propose final terms'; end if;
  if v_session.status in ('agreed','cancelled','human_review') then raise exception 'This negotiation is not open for a new agreement'; end if;

  select o.status,r.status into v_offer_status,v_request_status
  from public.offers o join public.service_requests r on r.id=o.request_id
  where o.id=v_session.offer_id and o.request_id=v_session.request_id
    and o.provider_organization_id=v_session.provider_organization_id
  for update of o,r;
  if not found or v_offer_status <> 'accepted' or v_request_status <> 'in_progress' then
    raise exception 'Final terms can be proposed only after the customer accepts this offer and the request is in progress';
  end if;

  select * into v_agreement from public.deal_agreements where session_id=p_session_id for update;
  if found then
    if v_agreement.status='agreed' then raise exception 'This agreement has already been completed'; end if;
    if v_agreement.status='partially_approved' then raise exception 'The other party has already approved these terms; do not replace them'; end if;
    update public.deal_agreements set final_terms=p_final_terms,status='proposed',
      customer_approved_at=null,provider_approved_at=null,agreed_at=null,updated_at=now()
    where id=v_agreement.id returning * into v_agreement;
  else
    insert into public.deal_agreements(session_id,final_terms,status)
    values(p_session_id,p_final_terms,'proposed') returning * into v_agreement;
  end if;
  update public.negotiation_sessions set status='awaiting_customer_approval',updated_at=now() where id=p_session_id;
  return v_agreement.id;
end;
$function$;

create or replace function public.approve_negotiated_agreement(p_agreement_id uuid)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement public.deal_agreements%rowtype;
  v_is_customer boolean;
  v_is_provider boolean;
  v_offer_status text;
  v_request_status text;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  select * into v_agreement from public.deal_agreements where id=p_agreement_id for update;
  if not found then raise exception 'Agreement not found'; end if;
  select * into v_session from public.negotiation_sessions where id=v_agreement.session_id for update;
  if not found then raise exception 'Negotiation session not found'; end if;

  v_is_customer := private.has_org_role(v_session.customer_organization_id,array['owner','admin','manager']);
  v_is_provider := private.has_org_role(v_session.provider_organization_id,array['owner','admin','manager']);
  if v_is_customer and v_is_provider then raise exception 'One user cannot approve both sides of an agreement'; end if;
  if not v_is_customer and not v_is_provider then raise exception 'Only an authorized deal participant can approve'; end if;
  if v_agreement.status='rejected' then raise exception 'Agreement was rejected'; end if;
  if v_agreement.status='agreed' then return 'agreed'; end if;
  if v_agreement.status not in ('proposed','partially_approved') then raise exception 'Agreement is not awaiting approval'; end if;

  select o.status,r.status into v_offer_status,v_request_status
  from public.offers o join public.service_requests r on r.id=o.request_id
  where o.id=v_session.offer_id and o.request_id=v_session.request_id
    and o.provider_organization_id=v_session.provider_organization_id
  for update of o,r;
  if not found or v_offer_status <> 'accepted' or v_request_status <> 'in_progress' then
    raise exception 'Agreement approval requires an accepted offer and an in-progress request';
  end if;

  if v_is_customer and v_agreement.customer_approved_at is null then
    update public.deal_agreements set customer_approved_at=now(),updated_at=now() where id=p_agreement_id;
  elsif v_is_provider and v_agreement.provider_approved_at is null then
    update public.deal_agreements set provider_approved_at=now(),updated_at=now() where id=p_agreement_id;
  end if;
  select * into v_agreement from public.deal_agreements where id=p_agreement_id;
  if v_agreement.customer_approved_at is not null and v_agreement.provider_approved_at is not null then
    update public.deal_agreements set status='agreed',agreed_at=coalesce(agreed_at,now()),updated_at=now() where id=p_agreement_id;
    update public.negotiation_sessions set status='agreed',updated_at=now() where id=v_session.id;
    return 'agreed';
  end if;
  update public.deal_agreements set status='partially_approved',updated_at=now() where id=p_agreement_id and status='proposed';
  update public.negotiation_sessions
  set status=case when v_is_customer then 'awaiting_provider_approval' else 'awaiting_customer_approval' end,
      updated_at=now()
  where id=v_session.id;
  return 'awaiting_other_party';
end;
$function$;

revoke all on function public.propose_negotiated_agreement(uuid,jsonb) from public,anon;
grant execute on function public.propose_negotiated_agreement(uuid,jsonb) to authenticated;
revoke all on function public.approve_negotiated_agreement(uuid) from public,anon;
grant execute on function public.approve_negotiated_agreement(uuid) to authenticated;
