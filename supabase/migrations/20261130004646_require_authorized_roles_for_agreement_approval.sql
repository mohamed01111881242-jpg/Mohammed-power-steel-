
create or replace function public.approve_negotiated_agreement(p_agreement_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement public.deal_agreements%rowtype;
  v_is_customer boolean;
  v_is_provider boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required';
  end if;

  select * into v_agreement
  from public.deal_agreements
  where id = p_agreement_id
  for update;
  if not found then raise exception 'Agreement not found'; end if;

  select * into v_session
  from public.negotiation_sessions
  where id = v_agreement.session_id
  for update;
  if not found then raise exception 'Negotiation session not found'; end if;

  -- Only organization owners, admins, and managers may accept binding terms.
  v_is_customer := private.has_org_role(
    v_session.customer_organization_id,
    array['owner','admin','manager']
  );
  v_is_provider := private.has_org_role(
    v_session.provider_organization_id,
    array['owner','admin','manager']
  );

  if v_is_customer and v_is_provider then
    raise exception 'One user cannot approve both sides of an agreement';
  end if;
  if not v_is_customer and not v_is_provider then
    raise exception 'Only an authorized deal participant can approve';
  end if;
  if v_agreement.status = 'rejected' then
    raise exception 'Agreement was rejected';
  end if;
  if v_agreement.status = 'agreed' then
    return 'agreed';
  end if;
  if v_agreement.status not in ('proposed','partially_approved') then
    raise exception 'Agreement is not awaiting approval';
  end if;

  if v_is_customer and v_agreement.customer_approved_at is null then
    update public.deal_agreements
    set customer_approved_at = now(), updated_at = now()
    where id = p_agreement_id;
  elsif v_is_provider and v_agreement.provider_approved_at is null then
    update public.deal_agreements
    set provider_approved_at = now(), updated_at = now()
    where id = p_agreement_id;
  end if;

  select * into v_agreement
  from public.deal_agreements
  where id = p_agreement_id;

  if v_agreement.customer_approved_at is not null
     and v_agreement.provider_approved_at is not null then
    update public.deal_agreements
    set status = 'agreed',
        agreed_at = coalesce(agreed_at, now()),
        updated_at = now()
    where id = p_agreement_id;
    update public.negotiation_sessions
    set status = 'agreed', updated_at = now()
    where id = v_session.id;
    return 'agreed';
  end if;

  update public.deal_agreements
  set status = 'partially_approved', updated_at = now()
  where id = p_agreement_id and status = 'proposed';

  update public.negotiation_sessions
  set status = case
      when v_is_customer then 'awaiting_provider_approval'
      else 'awaiting_customer_approval'
    end,
    updated_at = now()
  where id = v_session.id;

  return 'awaiting_other_party';
end;
$$;

revoke all on function public.approve_negotiated_agreement(uuid) from public, anon;
grant execute on function public.approve_negotiated_agreement(uuid) to authenticated;
