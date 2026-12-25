
alter table public.organizations
  drop constraint if exists organizations_account_type_check;
alter table public.organizations
  add constraint organizations_account_type_check
  check (account_type = any (array[
    'company','contractor','workshop','factory','professional','supplier','customer',
    'restaurant','delivery_company'
  ]::text[]));

alter table public.service_requests
  drop constraint if exists service_requests_request_type_check;
alter table public.service_requests
  add constraint service_requests_request_type_check
  check (request_type = any (array[
    'execution','contracting','manufacturing','materials','worker','product','other',
    'food_order','delivery'
  ]::text[]));

create or replace function public.create_organization_with_owner(
  p_name text,
  p_account_type text,
  p_description text default null,
  p_city text default null,
  p_phone text default null,
  p_whatsapp_phone text default null,
  p_specialties text[] default '{}'::text[],
  p_service_areas text[] default '{}'::text[]
)
returns uuid
language plpgsql
set search_path to ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_org_id uuid;
begin
  if v_user_id is null then
    raise exception 'Sign in is required';
  end if;
  if nullif(trim(p_name), '') is null then
    raise exception 'Business name is required';
  end if;
  if p_account_type not in (
    'company','contractor','workshop','factory','professional','supplier','customer',
    'restaurant','delivery_company'
  ) then
    raise exception 'Invalid account type';
  end if;

  insert into public.organizations
    (name, account_type, description, city, phone, whatsapp_phone, created_by,
     specialties, service_areas, is_listed)
  values
    (trim(p_name), p_account_type, nullif(trim(p_description), ''),
     nullif(trim(p_city), ''), nullif(trim(p_phone), ''),
     nullif(trim(p_whatsapp_phone), ''), v_user_id,
     coalesce(p_specialties, '{}'), coalesce(p_service_areas, '{}'), true)
  returning id into v_org_id;

  insert into public.memberships (organization_id, user_id, member_role)
  values (v_org_id, v_user_id, 'owner');

  return v_org_id;
end;
$function$;
