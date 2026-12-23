-- Create a binding agreement only after an offer has been accepted.
-- Terms are supplied by an authorized human participant; the AI cannot create or approve them.
create or replace function public.propose_negotiated_agreement(
  p_session_id uuid,
  p_final_terms jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement_id uuid;
  v_is_customer boolean;
  v_is_provider boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required';
  end if;

  if p_final_terms is null
     or jsonb_typeof(p_final_terms) <> 'object'
     or p_final_terms = '{}'::jsonb then
    raise exception 'Final terms must be a non-empty JSON object';
  end if;

  select * into v_session
  from public.negotiation_sessions
  where id = p_session_id
  for update;
  if not found then raise exception 'Negotiation session not found'; end if;

  v_is_customer := private.has_org_role(
    v_session.customer_organization_id, array['owner','admin','manager']
  );
  v_is_provider := private.has_org_role(
    v_session.provider_organization_id, array['owner','admin','manager']
  );

  if v_is_customer and v_is_provider then
    raise exception 'One user cannot represent both sides';
  end if;
  if not v_is_customer and not v_is_provider then
    raise exception 'Only an authorized deal participant can propose terms';
  end if;
  if v_session.status in ('agreed','cancelled') then
    raise exception 'This negotiation is closed';
  end if;

  if not exists (
    select 1 from public.offers o
    where o.id = v_session.offer_id
      and o.request_id = v_session.request_id
      and o.status = 'accepted'
  ) then
    raise exception 'The offer must be accepted before final terms are proposed';
  end if;

  if exists (
    select 1 from public.deal_agreements a
    where a.session_id = p_session_id
  ) then
    raise exception 'An agreement already exists; start a new negotiation to change terms';
  end if;

  insert into public.deal_agreements(session_id, final_terms, status)
  values (p_session_id, p_final_terms, 'proposed')
  returning id into v_agreement_id;

  update public.negotiation_sessions
  set status = case
      when v_is_customer then 'awaiting_provider_approval'
      else 'awaiting_customer_approval'
    end,
    updated_at = now()
  where id = p_session_id;

  return v_agreement_id;
end;
$$;

revoke all on function public.propose_negotiated_agreement(uuid,jsonb) from public, anon;
grant execute on function public.propose_negotiated_agreement(uuid,jsonb) to authenticated;
