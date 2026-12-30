-- Separate, owner-reviewed workflow for standalone Maaref company applications.
-- This does not create or activate an app instance and does not record payment.

create table if not exists public.company_app_provisioning_requests (
  id uuid primary key default gen_random_uuid(),
  requester_user_id uuid not null references auth.users(id) on delete restrict,
  organization_id uuid references public.organizations(id) on delete restrict,
  company_name text not null check (length(btrim(company_name)) between 2 and 160),
  application_name text not null check (length(btrim(application_name)) between 2 and 160),
  application_kind text not null check (application_kind in ('marketplace','delivery','booking','custom')),
  requested_mode text not null check (requested_mode in ('license_purchase','subscription_rental')),
  brand_details jsonb not null default '{}'::jsonb check (jsonb_typeof(brand_details) = 'object'),
  requester_note text not null default '' check (length(requester_note) <= 3000),
  status text not null default 'pending'
    check (status in ('pending','under_review','approved','rejected','provisioning','active')),
  response_note text not null default '' check (length(response_note) <= 2000),
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists company_app_requests_owner_created_idx
  on public.company_app_provisioning_requests(requester_user_id, created_at desc);
create index if not exists company_app_requests_status_created_idx
  on public.company_app_provisioning_requests(status, created_at desc);

alter table public.company_app_provisioning_requests enable row level security;
revoke all on public.company_app_provisioning_requests from public, anon, authenticated;
grant select on public.company_app_provisioning_requests to authenticated;

drop policy if exists company_app_requests_select_owner_or_platform on public.company_app_provisioning_requests;
create policy company_app_requests_select_owner_or_platform
on public.company_app_provisioning_requests for select to authenticated
using (requester_user_id = (select auth.uid()) or private.is_platform_admin());

create or replace function public.submit_company_app_provisioning_request(
  p_company_name text,
  p_application_name text,
  p_application_kind text,
  p_requested_mode text,
  p_organization_id uuid default null,
  p_brand_details jsonb default '{}'::jsonb,
  p_requester_note text default ''
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_request_id uuid;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if nullif(btrim(p_company_name), '') is null or nullif(btrim(p_application_name), '') is null then
    raise exception 'Company and application names are required';
  end if;
  if p_application_kind not in ('marketplace','delivery','booking','custom') then
    raise exception 'Unsupported application kind';
  end if;
  if p_requested_mode not in ('license_purchase','subscription_rental') then
    raise exception 'Unsupported commercial mode';
  end if;
  if p_organization_id is not null and not private.has_org_role(p_organization_id, array['owner','admin']) then
    raise exception 'Only an organization owner or admin may submit for this organization';
  end if;
  if p_brand_details is not null and jsonb_typeof(p_brand_details) <> 'object' then
    raise exception 'Brand details must be a JSON object';
  end if;

  insert into public.company_app_provisioning_requests
    (requester_user_id, organization_id, company_name, application_name,
     application_kind, requested_mode, brand_details, requester_note)
  values
    (v_user_id, p_organization_id, btrim(p_company_name), btrim(p_application_name),
     p_application_kind, p_requested_mode, coalesce(p_brand_details, '{}'::jsonb),
     left(coalesce(p_requester_note, ''), 3000))
  returning id into v_request_id;
  return v_request_id;
end;
$function$;

revoke all on function public.submit_company_app_provisioning_request(text,text,text,text,uuid,jsonb,text) from public, anon;
grant execute on function public.submit_company_app_provisioning_request(text,text,text,text,uuid,jsonb,text) to authenticated;

create or replace function public.admin_review_company_app_provisioning_request(
  p_request_id uuid,
  p_new_status text,
  p_response_note text default ''
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.company_app_provisioning_requests%rowtype;
  v_allowed boolean := false;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required';
  end if;
  if p_new_status not in ('under_review','approved','rejected','provisioning','active') then
    raise exception 'Unsupported review status';
  end if;

  select * into v_request
  from public.company_app_provisioning_requests
  where id = p_request_id
  for update;
  if not found then raise exception 'Application request not found'; end if;

  v_allowed := case v_request.status
    when 'pending' then p_new_status in ('under_review','approved','rejected')
    when 'under_review' then p_new_status in ('approved','rejected')
    when 'approved' then p_new_status in ('provisioning','rejected')
    when 'provisioning' then p_new_status in ('active','rejected')
    else false
  end;
  if not v_allowed then
    raise exception 'Invalid application request state transition: % -> %', v_request.status, p_new_status;
  end if;

  update public.company_app_provisioning_requests
  set status = p_new_status,
      response_note = left(coalesce(p_response_note, ''), 2000),
      reviewed_by = (select auth.uid()),
      reviewed_at = now(),
      updated_at = now()
  where id = p_request_id;

  insert into public.platform_admin_audit_log
    (actor_user_id, action, entity_type, entity_id, details)
  values (
    (select auth.uid()), 'company_app_request_status_changed',
    'company_app_provisioning_request', p_request_id,
    jsonb_build_object(
      'previous_status', v_request.status,
      'new_status', p_new_status,
      'requester_user_id', v_request.requester_user_id,
      'organization_id', v_request.organization_id,
      'requested_mode', v_request.requested_mode,
      'note', left(coalesce(p_response_note, ''), 2000)
    )
  );

  return jsonb_build_object('id', p_request_id, 'status', p_new_status);
end;
$function$;

revoke all on function public.admin_review_company_app_provisioning_request(uuid,text,text) from public, anon;
grant execute on function public.admin_review_company_app_provisioning_request(uuid,text,text) to authenticated;

-- No client UPDATE/DELETE policy or direct table write grants.
-- 'active' records administrative completion only; it does not create a deployment,
-- license entitlement, subscription, invoice, or payment.
