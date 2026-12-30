-- Admin-only lifecycle for company onboarding requests.
-- This phase can submit, review, reject, or cancel a request. It deliberately
-- cannot mark a request approved or provision a tenant/license; approval must
-- be performed by a later atomic provisioning RPC after the isolated DB tests pass.

begin;

create or replace function public.commercial_owner_update_company_onboarding_status(
  p_request_id uuid,
  p_status text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request commercial.company_onboarding_requests%rowtype;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  if p_request_id is null or p_status is null
     or p_status not in ('submitted','reviewing','rejected','cancelled') then
    raise exception 'invalid company onboarding request or target status' using errcode = '22023';
  end if;

  select r.* into v_request
  from commercial.company_onboarding_requests r
  where r.id = p_request_id
  for update;

  if not found then
    raise exception 'company onboarding request not found' using errcode = '22023';
  end if;

  if not (
    (v_request.status = 'draft' and p_status in ('submitted','cancelled'))
    or (v_request.status = 'submitted' and p_status in ('reviewing','rejected','cancelled'))
    or (v_request.status = 'reviewing' and p_status in ('rejected','cancelled'))
  ) then
    raise exception 'invalid company onboarding status transition: % -> %', v_request.status, p_status
      using errcode = '22023';
  end if;

  update commercial.company_onboarding_requests
  set status = p_status, updated_at = now()
  where id = p_request_id;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values (
    auth.uid(),
    'company_onboarding_status_changed',
    'company_onboarding_requests',
    p_request_id,
    jsonb_build_object('from_status',v_request.status,'to_status',p_status)
  );

  return jsonb_build_object('request_id',p_request_id,'status',p_status,'updated_at',now());
end
$function$;

revoke all on function public.commercial_owner_update_company_onboarding_status(uuid,text)
  from public, anon, authenticated;
grant execute on function public.commercial_owner_update_company_onboarding_status(uuid,text)
  to authenticated;

-- Keep the established RPC name for compatibility, but expose every request
-- state to the platform owner so submitted/reviewing/rejected records remain visible.
create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,
    'display_name',r.display_name,
    'owner_email',u.email,
    'source_type',r.source_type,
    'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,
    'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,
    'product_id',r.product_id,
    'plan_id',r.plan_id,
    'request_details',r.request_details,
    'status',r.status,
    'created_at',r.created_at,
    'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id;

  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts()
  from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts()
  to authenticated;

commit;
