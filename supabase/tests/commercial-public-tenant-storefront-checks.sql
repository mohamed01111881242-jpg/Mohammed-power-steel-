-- Structural checks for public storefront publication and data minimization.
do $$
declare v_def text;
begin
 if to_regprocedure('public.commercial_tenant_set_publication(uuid,boolean)') is null
  or to_regprocedure('public.commercial_public_tenant_storefront(text,text)') is null then
  raise exception 'public storefront RPCs are missing';
 end if;
 select pg_get_functiondef('public.commercial_tenant_set_publication(uuid,boolean)'::regprocedure) into v_def;
 if v_def not like '%member_role%owner%'
  or v_def not like '%tenant.manage_profile%'
  or v_def not like '%public_slug%'
  or v_def not like '%verified%'
  or v_def not like '%restaurants.max%'
  or v_def not like '%price_options%'
  or v_def not like '%addons%'
  or v_def not like '%image_url%'
  or v_def not like '%is_listed%'
  or v_def not like '%is_available%'
  or v_def not like '%p_enabled is null%' then
  raise exception 'publication must be owner-only, delegated, licensed, and require listed restaurant menu data';
 end if;
 select pg_get_functiondef('public.commercial_public_tenant_storefront(text,text)'::regprocedure) into v_def;
 if v_def not like '%public_enabled%'
  or v_def not like '%custom_domain_status%verified%'
  or v_def not like '%lifecycle_status%'
  or v_def not like '%restaurants.max%'
  or v_def like '%contact_email%'
  or v_def like '%financial_ledger%'
  or v_def like '%tenant_memberships%' then
  raise exception 'public storefront must be published, verified for custom domains, licensed, and data-minimized';
 end if;
 if has_function_privilege('anon','public.commercial_tenant_set_publication(uuid,boolean)','EXECUTE')
  or not has_function_privilege('anon','public.commercial_public_tenant_storefront(text,text)','EXECUTE') then
  raise exception 'public execution grants are incorrect';
 end if;
end $$;
