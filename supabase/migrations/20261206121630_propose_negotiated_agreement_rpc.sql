-- Restore the provider-side final agreement proposal RPC used by provider.html.
create or replace function public.propose_negotiated_agreement(
  p_session_id uuid,
  p_final_terms jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement public.deal_agreements%rowtype;
  v_is_customer boolean;
  v_is_provider boolean;
  v_price numeric;
  v_days numeric;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required';
  end if;

  if p_final_terms is null or jsonb_typeof(p_final_terms) <> 'object' then
    raise exception 'Final terms must be a JSON object';
  end if;

  if jsonb_typeof(p_final_terms->'price_egp') <> 'number' then
    raise exception 'A numeric final price is required';
  end if;
  v_price := (p_final_terms->>'price_egp')::numeric;
  if v_price <= 0 or v_price > 1000000000 then
    raise exception 'Final price is outside the allowed range';
  end if;

  if jsonb_typeof(p_final_terms->'scope') <> 'string'
     or length(btrim(p_final_terms->>'scope')) < 5
     or length(p_final_terms->>'scope') > 5000 then
    raise exception 'A clear scope and specification is required';
  end if;

  if jsonb_typeof(p_final_terms->'payment_terms') <> 'string'
     or length(btrim(p_final_terms->>'payment_terms')) < 2
     or length(p_final_terms->>'payment_terms') > 2000 then
    raise exception 'Payment terms are required';
  end if;

  if jsonb_typeof(p_final_terms->'warranty') <> 'string'
     or length(btrim(p_final_terms->>'warranty')) < 2
     or length(p_final_terms->>'warranty') > 2000 then
    raise exception 'Warranty terms must be stated, including if there is no warranty';
  end if;

  if p_final_terms ? 'execution_days' and p_final_terms->'execution_days' <> 'null'::jsonb then
    if jsonb_typeof(p_final_terms->'execution_days') <> 'number' then
      raise exception 'Execution days must be a whole number or null';
    end if;
    v_days := (p_final_terms->>'execution_days')::numeric;
    if v_days <> trunc(v_days) or v_days < 1 or v_days > 3650 then
      raise exception 'Execution days must be between 1 and 3650';
    end if;
  end if;

  select * into v_session
  from public.negotiation_sessions
  where id = p_session_id
  for update;
  if not found then
    raise exception 'Negotiation session not found';
  end if;

  v_is_customer := private.has_org_role(
    v_session.customer_organization_id,
    array['owner','admin','manager']
  );
  v_is_provider := private.has_org_role(
    v_session.provider_organization_id,
    array['owner','admin','manager']
  );

  if v_is_customer and v_is_provider then
    raise exception 'One user cannot represent both parties';
  end if;
  if not v_is_provider then
    raise exception 'Only an authorized provider representative can propose final terms';
  end if;
  if v_session.status in ('agreed','cancelled','human_review') then
    raise exception 'This negotiation is not open for a new agreement';
  end if;

  select * into v_agreement
  from public.deal_agreements
  where session_id = p_session_id
  for update;

  if found then
    if v_agreement.status = 'agreed' then
      raise exception 'This agreement has already been completed';
    end if;
    if v_agreement.status = 'partially_approved' then
      raise exception 'The other party has already approved these terms; do not replace them';
    end if;

    update public.deal_agreements
    set final_terms = p_final_terms,
        status = 'proposed',
        customer_approved_at = null,
        provider_approved_at = null,
        agreed_at = null,
        updated_at = now()
    where id = v_agreement.id
    returning * into v_agreement;
  else
    insert into public.deal_agreements(session_id, final_terms, status)
    values (p_session_id, p_final_terms, 'proposed')
    returning * into v_agreement;
  end if;

  update public.negotiation_sessions
  set status = 'awaiting_customer_approval',
      updated_at = now()
  where id = p_session_id;

  return v_agreement.id;
end;
$function$;

revoke all on function public.propose_negotiated_agreement(uuid, jsonb) from public, anon;
grant execute on function public.propose_negotiated_agreement(uuid, jsonb) to authenticated, service_role;

comment on function public.propose_negotiated_agreement(uuid, jsonb)
is 'Allows an authorized provider representative to submit or revise final negotiated terms before either party has approved them.';
