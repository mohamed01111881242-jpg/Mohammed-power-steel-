-- Platform-owner delegated access policies for direct companies and resellers.
-- Feature branch only. Policies default to deny; enforcement is server-side.
begin;

create table if not exists commercial.owner_access_policies (
  id uuid primary key default gen_random_uuid(),
  scope_type text not null check (scope_type in ('reseller','tenant')),
  scope_id uuid not null,
  capability_key text not null,
  is_allowed boolean not null default false,
  updated_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(scope_type, scope_id, capability_key)
);
alter table commercial.owner_access_policies enable row level security;
revoke all on commercial.owner_access_policies from public, anon, authenticated;
drop trigger if exists commercial_owner_access_policies_audit on commercial.owner_access_policies;
create trigger commercial_owner_access_policies_audit
after insert or update or delete on commercial.owner_access_policies
for each row execute function commercial.capture_audit_event();

create or replace function private.commercial_scope_access_allowed(
  p_scope_type text, p_scope_id uuid, p_capability_key text
) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((
    select p.is_allowed
    from commercial.owner_access_policies p
    where p.scope_type = p_scope_type
      and p.scope_id = p_scope_id
      and p.capability_key = p_capability_key
  ), false);
$$;
revoke all on function private.commercial_scope_access_allowed(text,uuid,text) from public, anon, authenticated;

create or replace function public.commercial_reseller_access()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v_reseller_id uuid; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
  select r.id into v_reseller_id from commercial.resellers r
  where r.owner_user_id=auth.uid()
  order by case r.status when 'active' then 0 when 'pending' then 1 when 'suspended' then 2 else 3 end, r.created_at desc
  limit 1;
  if v_reseller_id is null then raise exception 'reseller account not found' using errcode='42501'; end if;
  select jsonb_build_object(
    'reseller_id',v_reseller_id,
    'create_companies',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.create_companies'),
    'view_companies',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_companies'),
    'view_grants',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_grants'),
    'view_finance',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_finance'),
    'report_collections',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.report_collections'),
    'manage_customer_pricing',private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.manage_customer_pricing')
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_access_targets()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'resellers', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.legal_name,'status',r.status) order by r.created_at desc) from commercial.resellers r), '[]'::jsonb),
    'tenants', coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.display_name,'status',t.status,'source_type',t.source_type) order by t.created_at desc) from commercial.business_tenants t), '[]'::jsonb),
    'policies', coalesce((select jsonb_agg(jsonb_build_object('scope_type',p.scope_type,'scope_id',p.scope_id,'capability_key',p.capability_key,'is_allowed',p.is_allowed,'updated_at',p.updated_at) order by p.scope_type,p.scope_id,p.capability_key) from commercial.owner_access_policies p), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_set_access_policy(
  p_scope_type text, p_scope_id uuid, p_capability_key text, p_is_allowed boolean
) returns void
language plpgsql security definer set search_path = ''
as $$
declare v_exists boolean;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_scope_type not in ('reseller','tenant') or p_scope_id is null or p_is_allowed is null then
    raise exception 'invalid policy target or value' using errcode='22023';
  end if;
  if p_scope_type='reseller' then
    select exists(select 1 from commercial.resellers where id=p_scope_id) into v_exists;
  else
    select exists(select 1 from commercial.business_tenants where id=p_scope_id) into v_exists;
  end if;
  if not v_exists then raise exception 'policy target not found' using errcode='22023'; end if;

  if (p_scope_type='reseller' and p_capability_key not in (
    'reseller.view_companies','reseller.view_grants','reseller.create_companies','reseller.view_finance',
    'reseller.report_collections','reseller.manage_customer_pricing'
  )) or (p_scope_type='tenant' and p_capability_key not in (
    'tenant.view_dashboard','tenant.manage_profile','tenant.manage_members',
    'tenant.manage_branches','tenant.manage_catalog','tenant.manage_orders',
    'tenant.view_finance','tenant.view_reports','tenant.manage_integrations'
  )) then
    raise exception 'capability is not in the approved permission catalog' using errcode='22023';
  end if;

  insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed,updated_by)
  values(p_scope_type,p_scope_id,p_capability_key,p_is_allowed,auth.uid())
  on conflict(scope_type,scope_id,capability_key) do update
    set is_allowed=excluded.is_allowed, updated_by=excluded.updated_by, updated_at=now();

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'owner_access_policy_changed','owner_access_policies',p_scope_id,
    jsonb_build_object('scope_type',p_scope_type,'capability_key',p_capability_key,'is_allowed',p_is_allowed));
end;
$$;

-- Stop delegated reseller company creation unless the platform owner explicitly permits it.
create or replace function commercial.enforce_reseller_company_creation_policy()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.source_type='reseller'
     and exists(select 1 from commercial.resellers r where r.id=new.reseller_id and r.owner_user_id=auth.uid())
     and not private.commercial_scope_access_allowed('reseller',new.reseller_id,'reseller.create_companies') then
    raise exception 'platform owner has not authorized this reseller to create companies' using errcode='42501';
  end if;
  return new;
end;
$$;
revoke all on function commercial.enforce_reseller_company_creation_policy() from public, anon, authenticated;
drop trigger if exists commercial_reseller_company_creation_policy on commercial.business_tenants;
create trigger commercial_reseller_company_creation_policy
before insert on commercial.business_tenants
for each row execute function commercial.enforce_reseller_company_creation_policy();

-- Wrap existing reseller read APIs so owner policy is enforced before data reaches the browser.
alter function public.commercial_reseller_dashboard() rename to commercial_reseller_dashboard_unfiltered;
alter function public.commercial_reseller_financial_dashboard() rename to commercial_reseller_financial_dashboard_unfiltered;
revoke all on function public.commercial_reseller_dashboard_unfiltered() from public,anon,authenticated;
revoke all on function public.commercial_reseller_financial_dashboard_unfiltered() from public,anon,authenticated;

create or replace function public.commercial_reseller_dashboard()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_reseller_id uuid; v_result jsonb;
begin
  select r.id into v_reseller_id from commercial.resellers r
  where r.owner_user_id=auth.uid()
  order by case r.status when 'active' then 0 when 'pending' then 1 when 'suspended' then 2 else 3 end,r.created_at desc limit 1;
  if v_reseller_id is null then raise exception 'reseller account not found' using errcode='42501'; end if;
  v_result:=public.commercial_reseller_dashboard_unfiltered();
  if not private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_companies') then
    v_result:=jsonb_set(v_result,'{tenants}','[]'::jsonb,true);
  end if;
  if not private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_grants') then
    v_result:=jsonb_set(v_result,'{grants}','[]'::jsonb,true);
  end if;
  return v_result;
end;
$$;

create or replace function public.commercial_reseller_financial_dashboard()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_reseller_id uuid; v_result jsonb;
begin
  select r.id into v_reseller_id from commercial.resellers r
  where r.owner_user_id=auth.uid()
  order by case r.status when 'active' then 0 when 'pending' then 1 when 'suspended' then 2 else 3 end,r.created_at desc limit 1;
  if v_reseller_id is null then raise exception 'reseller account not found' using errcode='42501'; end if;
  v_result:=public.commercial_reseller_financial_dashboard_unfiltered();
  if not private.commercial_scope_access_allowed('reseller',v_reseller_id,'reseller.view_finance') then
    v_result:=jsonb_build_object('invoices','[]'::jsonb,'collection_reports','[]'::jsonb,'settlements','[]'::jsonb,'ledger','[]'::jsonb);
  end if;
  return v_result;
end;
$$;

create or replace function commercial.enforce_reseller_finance_submission_policy()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if exists(select 1 from commercial.resellers r where r.id=new.reseller_id and r.owner_user_id=auth.uid())
     and not private.commercial_scope_access_allowed('reseller',new.reseller_id,'reseller.report_collections') then
    raise exception 'platform owner has not authorized reseller finance submissions' using errcode='42501';
  end if;
  return new;
end;
$$;
revoke all on function commercial.enforce_reseller_finance_submission_policy() from public,anon,authenticated;
drop trigger if exists commercial_reseller_collection_report_policy on commercial.collection_reports;
create trigger commercial_reseller_collection_report_policy before insert on commercial.collection_reports
for each row execute function commercial.enforce_reseller_finance_submission_policy();
drop trigger if exists commercial_reseller_settlement_report_policy on commercial.settlement_records;
create trigger commercial_reseller_settlement_report_policy before insert on commercial.settlement_records
for each row execute function commercial.enforce_reseller_finance_submission_policy();

create or replace function commercial.enforce_reseller_custom_pricing_policy()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.reseller_id is not null
     and exists(select 1 from commercial.resellers r where r.id=new.reseller_id and r.owner_user_id=auth.uid())
     and coalesce((new.contract_snapshot->>'discount_percent')::numeric,0)>0
     and not private.commercial_scope_access_allowed('reseller',new.reseller_id,'reseller.manage_customer_pricing') then
    raise exception 'platform owner has not authorized reseller customer pricing' using errcode='42501';
  end if;
  return new;
end;
$$;
revoke all on function commercial.enforce_reseller_custom_pricing_policy() from public,anon,authenticated;
drop trigger if exists commercial_reseller_custom_pricing_policy on commercial.tenant_licenses;
create trigger commercial_reseller_custom_pricing_policy before insert on commercial.tenant_licenses
for each row execute function commercial.enforce_reseller_custom_pricing_policy();

revoke all on function public.commercial_reseller_dashboard() from public,anon,authenticated;
revoke all on function public.commercial_reseller_financial_dashboard() from public,anon,authenticated;
grant execute on function public.commercial_reseller_dashboard() to authenticated;
grant execute on function public.commercial_reseller_financial_dashboard() to authenticated;

revoke all on function public.commercial_reseller_access() from public,anon,authenticated;
revoke all on function public.commercial_owner_access_targets() from public,anon,authenticated;
revoke all on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.commercial_reseller_access() to authenticated;
grant execute on function public.commercial_owner_access_targets() to authenticated;
grant execute on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) to authenticated;

commit;
