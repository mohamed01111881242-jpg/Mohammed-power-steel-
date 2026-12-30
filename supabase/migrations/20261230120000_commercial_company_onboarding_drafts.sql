-- Secure, non-operational company onboarding drafts.
-- Drafts are separate from business_tenants: saving one never creates a tenant,
-- membership, license, branch, operating unit, branding record, or public page.
-- Candidate migration only. Validate on disposable PostgreSQL before any deployment.

begin;

create table if not exists commercial.company_onboarding_requests (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  display_name text not null check (char_length(btrim(display_name)) between 2 and 180),
  source_type text not null check (source_type in ('direct','reseller')),
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  contact_email text,
  contact_phone text,
  product_id uuid references commercial.products(id) on delete restrict,
  plan_id uuid,
  request_details jsonb not null default '{}'::jsonb
    check (jsonb_typeof(request_details) = 'object'),
  status text not null default 'draft' check (status in ('draft','submitted','reviewing','approved','rejected','cancelled')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(plan_id, product_id)
    references commercial.product_plans(id, product_id) on delete restrict,
  check ((source_type = 'direct' and reseller_id is null)
      or (source_type = 'reseller' and reseller_id is not null))
);

create index if not exists commercial_company_onboarding_owner_idx
  on commercial.company_onboarding_requests(owner_user_id, updated_at desc);
create index if not exists commercial_company_onboarding_status_idx
  on commercial.company_onboarding_requests(status, updated_at desc);

alter table commercial.company_onboarding_requests enable row level security;
revoke all on commercial.company_onboarding_requests from public, anon, authenticated;

create or replace function public.commercial_owner_save_company_onboarding_draft(
  p_display_name text,
  p_owner_email text,
  p_source_type text,
  p_reseller_id uuid default null,
  p_contact_email text default null,
  p_contact_phone text default null,
  p_product_id uuid default null,
  p_plan_id uuid default null,
  p_request_details jsonb default '{}'::jsonb,
  p_request_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_owner_user_id uuid;
  v_request_id uuid;
  v_email text := lower(btrim(coalesce(p_owner_email,'')));
  v_allowed_keys constant text[] := array[
    'legal_name','responsible_name','activity_code','activity_subtype',
    'customer_types','services','city','region','address','map_url',
    'proposed_brand_name','primary_color','accent_color','public_slug',
    'requested_units','requested_features','requested_roles',
    'branch_limit','user_limit','collection_preferences'
  ];
  v_key text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or v_email = '' or position('@' in v_email) < 2 then
    raise exception 'valid company name and registered owner email are required' using errcode = '22023';
  end if;
  if p_source_type not in ('direct','reseller')
     or (p_source_type = 'direct' and p_reseller_id is not null)
     or (p_source_type = 'reseller' and p_reseller_id is null) then
    raise exception 'company source and reseller selection do not match' using errcode = '22023';
  end if;
  if p_request_details is null
     or jsonb_typeof(p_request_details) <> 'object'
     or octet_length(p_request_details::text) > 16384 then
    raise exception 'company setup details must be a JSON object no larger than 16 KB' using errcode = '22023';
  end if;

  for v_key in select jsonb_object_keys(p_request_details) loop
    if not (v_key = any(v_allowed_keys)) then
      raise exception 'unsupported company setup field: %', v_key using errcode = '22023';
    end if;
  end loop;

  if p_request_details ? 'activity_code'
     and (jsonb_typeof(p_request_details->'activity_code') <> 'string'
       or (p_request_details->>'activity_code') !~ '^[a-z][a-z0-9_]{1,63}
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1
    from commercial.product_plans pl
    join commercial.products p on p.id = pl.product_id
    where pl.id = p_plan_id and pl.product_id = p_product_id
      and pl.is_active = true
      and p.lifecycle_status in ('pilot','available')
  ) then
    raise exception 'selected plan must be active and belong to a pilot or available product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
) then
    raise exception 'activity code must use the approved lowercase code format' using errcode = '22023';
  end if;
  if p_request_details ? 'primary_color'
     and (jsonb_typeof(p_request_details->'primary_color') <> 'string'
       or (p_request_details->>'primary_color') !~ '^#[0-9A-Fa-f]{6}  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
) then
    raise exception 'primary color must be a six-digit hex color' using errcode = '22023';
  end if;
  if p_request_details ? 'branch_limit'
     and (jsonb_typeof(p_request_details->'branch_limit') <> 'number'
       or (p_request_details->>'branch_limit') !~ '^[0-9]+  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;

       or (p_request_details->>'branch_limit')::integer not between 1 and 1000) then
    raise exception 'branch limit must be a whole number from 1 to 1000' using errcode = '22023';
  end if;
  if p_request_details ? 'user_limit'
     and (jsonb_typeof(p_request_details->'user_limit') <> 'number'
       or (p_request_details->>'user_limit') !~ '^[0-9]+  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;

       or (p_request_details->>'user_limit')::integer not between 1 and 10000) then
    raise exception 'user limit must be a whole number from 1 to 10000' using errcode = '22023';
  end if;
  foreach v_key in array array['customer_types','services','requested_units','requested_features','requested_roles'] loop
    if p_request_details ? v_key
       and (jsonb_typeof(p_request_details->v_key) <> 'array'
         or jsonb_array_length(p_request_details->v_key) > 40) then
      raise exception 'company setup list % must be an array with at most 40 entries', v_key using errcode = '22023';
    end if;
  end loop;
  foreach v_key in array array['legal_name','responsible_name','activity_subtype','city','region','address','map_url','proposed_brand_name','accent_color','public_slug'] loop
    if p_request_details ? v_key
       and (jsonb_typeof(p_request_details->v_key) <> 'string'
         or char_length(p_request_details->>v_key) > 500) then
      raise exception 'company setup text field % is invalid or too long', v_key using errcode = '22023';
    end if;
  end loop;

  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
) then
    raise exception 'activity code must use the approved lowercase code format' using errcode = '22023';
  end if;

  if (p_product_id is null and p_plan_id is not null)
     or (p_product_id is not null and p_plan_id is null) then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1
    from commercial.product_plans pl
    join commercial.products p on p.id = pl.product_id
    where pl.id = p_plan_id and pl.product_id = p_product_id
      and pl.is_active = true
      and p.lifecycle_status in ('pilot','available')
  ) then
    raise exception 'selected plan must be active and belong to a pilot or available product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
) then
    raise exception 'activity code must use the approved lowercase code format' using errcode = '22023';
  end if;
  if p_request_details ? 'primary_color'
     and (jsonb_typeof(p_request_details->'primary_color') <> 'string'
       or (p_request_details->>'primary_color') !~ '^#[0-9A-Fa-f]{6}  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
) then
    raise exception 'primary color must be a six-digit hex color' using errcode = '22023';
  end if;
  if p_request_details ? 'branch_limit'
     and (jsonb_typeof(p_request_details->'branch_limit') <> 'number'
       or (p_request_details->>'branch_limit') !~ '^[0-9]+  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;

       or (p_request_details->>'branch_limit')::integer not between 1 and 1000) then
    raise exception 'branch limit must be a whole number from 1 to 1000' using errcode = '22023';
  end if;
  if p_request_details ? 'user_limit'
     and (jsonb_typeof(p_request_details->'user_limit') <> 'number'
       or (p_request_details->>'user_limit') !~ '^[0-9]+  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;

       or (p_request_details->>'user_limit')::integer not between 1 and 10000) then
    raise exception 'user limit must be a whole number from 1 to 10000' using errcode = '22023';
  end if;
  foreach v_key in array array['customer_types','services','requested_units','requested_features','requested_roles'] loop
    if p_request_details ? v_key
       and (jsonb_typeof(p_request_details->v_key) <> 'array'
         or jsonb_array_length(p_request_details->v_key) > 40) then
      raise exception 'company setup list % must be an array with at most 40 entries', v_key using errcode = '22023';
    end if;
  end loop;
  foreach v_key in array array['legal_name','responsible_name','activity_subtype','city','region','address','map_url','proposed_brand_name','accent_color','public_slug'] loop
    if p_request_details ? v_key
       and (jsonb_typeof(p_request_details->v_key) <> 'string'
         or char_length(p_request_details->>v_key) > 500) then
      raise exception 'company setup text field % is invalid or too long', v_key using errcode = '22023';
    end if;
  end loop;

  if p_product_id is null and p_plan_id is not null
     or p_product_id is not null and p_plan_id is null then
    raise exception 'product and plan must be selected together' using errcode = '22023';
  end if;
  if p_product_id is not null and not exists (
    select 1 from commercial.products p where p.id = p_product_id
  ) then
    raise exception 'selected product is not in the commercial catalog' using errcode = '22023';
  end if;
  if p_plan_id is not null and not exists (
    select 1 from commercial.product_plans pl
    where pl.id = p_plan_id and pl.product_id = p_product_id
  ) then
    raise exception 'selected plan does not belong to the selected product' using errcode = '22023';
  end if;

  if p_source_type = 'reseller' and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'selected reseller is not active within its contract window' using errcode = '22023';
  end if;
  if p_source_type = 'reseller' and p_product_id is not null and not exists (
    select 1 from commercial.reseller_product_grants g
    where g.reseller_id = p_reseller_id and g.product_id = p_product_id
      and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
      and (g.revoked_at is null)
  ) then
    raise exception 'selected reseller is not currently authorized for this product' using errcode = '42501';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;
  if v_owner_user_id is null then
    raise exception 'owner email is not registered in Maaref yet' using errcode = '22023';
  end if;

  if p_request_id is null then
    insert into commercial.company_onboarding_requests(
      owner_user_id, display_name, source_type, reseller_id,
      contact_email, contact_phone, product_id, plan_id,
      request_details, status, created_by
    ) values (
      v_owner_user_id, btrim(p_display_name), p_source_type, p_reseller_id,
      nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
      nullif(btrim(coalesce(p_contact_phone,'')), ''),
      p_product_id, p_plan_id, p_request_details, 'draft', auth.uid()
    ) returning id into v_request_id;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_created','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  else
    update commercial.company_onboarding_requests
    set owner_user_id=v_owner_user_id,
        display_name=btrim(p_display_name),
        source_type=p_source_type,
        reseller_id=p_reseller_id,
        contact_email=nullif(lower(btrim(coalesce(p_contact_email,''))), ''),
        contact_phone=nullif(btrim(coalesce(p_contact_phone,'')), ''),
        product_id=p_product_id,
        plan_id=p_plan_id,
        request_details=p_request_details,
        updated_at=now()
    where id=p_request_id and status='draft'
    returning id into v_request_id;
    if v_request_id is null then
      raise exception 'draft not found or no longer editable' using errcode = '22023';
    end if;
    insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
    values(auth.uid(),'company_onboarding_draft_updated','company_onboarding_requests',v_request_id,
      jsonb_build_object('source_type',p_source_type,'product_selected',p_product_id is not null));
  end if;

  return v_request_id;
end
$function$;

revoke all on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.commercial_owner_save_company_onboarding_draft(
  text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid
) to authenticated;

create or replace function public.commercial_owner_list_company_onboarding_drafts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.id,'display_name',r.display_name,'owner_email',u.email,
    'source_type',r.source_type,'reseller_id',r.reseller_id,
    'reseller_name',s.legal_name,'contact_email',r.contact_email,
    'contact_phone',r.contact_phone,'product_id',r.product_id,
    'plan_id',r.plan_id,'request_details',r.request_details,
    'status',r.status,'created_at',r.created_at,'updated_at',r.updated_at
  ) order by r.updated_at desc),'[]'::jsonb)
  into v_result
  from commercial.company_onboarding_requests r
  join auth.users u on u.id=r.owner_user_id
  left join commercial.resellers s on s.id=r.reseller_id
  where r.status='draft';
  return v_result;
end
$function$;

revoke all on function public.commercial_owner_list_company_onboarding_drafts() from public, anon, authenticated;
grant execute on function public.commercial_owner_list_company_onboarding_drafts() to authenticated;

commit;
