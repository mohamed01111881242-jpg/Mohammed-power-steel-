-- Align commercial restaurant units with the legacy organizations account_type.
-- Restaurant units are deliberately stored as account_type='company'; their trusted
-- commercial.tenant_organization_links.unit_type identifies them as restaurants.
-- Public visibility is controlled by explicit tenant publication, license, and active
-- unit/branch links, not by the legacy public-directory is_listed flag.
begin;

do $$
declare
  v_definition text;
  v_patched text;
  v_signature regprocedure;
begin
  v_signature := 'public.commercial_tenant_create_branch(uuid,uuid,text,text,text)'::regprocedure;
  select pg_get_functiondef(v_signature) into v_definition;
  v_patched := regexp_replace(
    v_definition,
    'o[.]account_type[[:space:]]*=[[:space:]]*''restaurant''',
    'o.account_type in (''company'', ''restaurant'')',
    'g'
  );
  if v_patched = v_definition then
    raise exception 'expected restaurant brand account_type check was not found in commercial_tenant_create_branch';
  end if;
  execute v_patched;

  v_signature := 'public.commercial_tenant_set_publication(uuid,boolean)'::regprocedure;
  select pg_get_functiondef(v_signature) into v_definition;
  v_patched := regexp_replace(
    v_definition,
    'o[.]account_type[[:space:]]*=[[:space:]]*''restaurant''',
    'o.account_type in (''company'', ''restaurant'')',
    'g'
  );
  v_patched := regexp_replace(
    v_patched,
    'and[[:space:]]+o[.]is_listed[[:space:]]*=[[:space:]]*true',
    '',
    'gi'
  );
  if v_patched = v_definition then
    raise exception 'expected restaurant publication eligibility checks were not found';
  end if;
  execute v_patched;

  v_signature := 'public.commercial_public_tenant_storefront(text,text)'::regprocedure;
  select pg_get_functiondef(v_signature) into v_definition;
  v_patched := regexp_replace(
    v_definition,
    'o[.]account_type[[:space:]]*=[[:space:]]*''restaurant''',
    'o.account_type in (''company'', ''restaurant'')',
    'g'
  );
  v_patched := regexp_replace(
    v_patched,
    'and[[:space:]]+o[.]is_listed[[:space:]]*=[[:space:]]*true',
    '',
    'gi'
  );
  if v_patched = v_definition then
    raise exception 'expected restaurant storefront visibility checks were not found';
  end if;
  execute v_patched;
end;
$$;

commit;
