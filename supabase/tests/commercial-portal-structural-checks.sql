-- Structural checks for commercial portal RPCs. Run only on isolated PostgreSQL after all feature migrations.

do $$
declare
  v_name text;
  v_oid regprocedure;
  v_def text;
begin
  foreach v_name in array array[
    'commercial_owner_dashboard()',
    'commercial_reseller_dashboard()',
    'commercial_reseller_create_tenant_for_email(text,text,uuid,uuid,numeric,text,text,timestamptz,timestamptz,timestamptz)',
    'commercial_owner_create_reseller_for_email(text,text,text,timestamptz,timestamptz)',
    'commercial_owner_set_reseller_status(uuid,text)',
    'commercial_owner_set_reseller_collection_mode(uuid,text)',
    'commercial_owner_revoke_reseller_product_grant(uuid,text)',
    'commercial_owner_set_product_lifecycle(uuid,text)',
    'commercial_owner_create_product_plan(uuid,text,text,text,numeric,text,boolean)',
    'commercial_owner_grant_reseller_product(uuid,uuid,integer,numeric,boolean,timestamptz,timestamptz)',
    'commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)',
    'commercial_tenant_accept_owner_invitation(uuid)'
  ] loop
    v_oid := to_regprocedure('public.' || v_name);
    if v_oid is null then raise exception 'missing function: %', v_name; end if;
    if not exists(select 1 from pg_proc p where p.oid=v_oid and p.prosecdef and p.proconfig @> array['search_path=""']::text[]) then
      raise exception 'function must be SECURITY DEFINER with empty search_path: %',v_name;
    end if;
    if has_function_privilege('anon',v_oid,'EXECUTE') then raise exception 'anon execute is forbidden: %',v_name; end if;
    if not has_function_privilege('authenticated',v_oid,'EXECUTE') then raise exception 'authenticated execute grant missing: %',v_name; end if;
    if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE') then
      raise exception 'PUBLIC execute is forbidden: %',v_name;
    end if;
  end loop;

  if not exists(select 1 from information_schema.columns where table_schema='commercial' and table_name='reseller_product_grants' and column_name='revoked_at') then
    raise exception 'reseller product grant revocation timestamp column missing';
  end if;

  v_oid:=to_regprocedure('public.commercial_reseller_create_tenant_for_email(text,text,uuid,uuid,numeric,text,text,timestamptz,timestamptz,timestamptz)');
  v_def:=pg_get_functiondef(v_oid);
  if position('auth.users' in v_def)=0 or position('auth.uid()' in v_def)=0 or position('commercial_reseller_create_tenant_with_license' in v_def)=0 then
    raise exception 'reseller email onboarding must resolve an existing account and delegate to the protected atomic transaction';
  end if;


  v_oid:=to_regprocedure('public.commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)');
  v_def:=pg_get_functiondef(v_oid);
  if position('g.revoked_at' in v_def)=0
     or position('latest product grant was revoked by the platform owner' in v_def)=0 then
    raise exception 'latest revoked reseller grant must block new tenant licensing without falling back to an older grant';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema='commercial' and table_name='reseller_product_grants'
      and column_name='revoked_at'
  ) then
    raise exception 'reseller product grant revocation timestamp column missing';
  end if;

  if exists(
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='commercial' and c.relkind in ('r','p')
    and (has_table_privilege('anon',c.oid,'SELECT') or has_table_privilege('anon',c.oid,'INSERT')
      or has_table_privilege('anon',c.oid,'UPDATE') or has_table_privilege('anon',c.oid,'DELETE')
      or has_table_privilege('authenticated',c.oid,'SELECT') or has_table_privilege('authenticated',c.oid,'INSERT')
      or has_table_privilege('authenticated',c.oid,'UPDATE') or has_table_privilege('authenticated',c.oid,'DELETE'))
  ) then raise exception 'commercial tables must remain inaccessible directly'; end if;
end;
$$;

-- Runtime tests still required:
-- owner dashboard and owner mutations reject non-platform-admin users.
-- reseller dashboard reveals only the authenticated reseller's data.
-- reseller A cannot read or create a tenant under reseller B.
-- unknown email, invalid product/plan, expired grant and quota overflow fail atomically.
-- collection mode changes affect only future license snapshots.
-- invited user can accept; unrelated authenticated user cannot.
-- pending license never activates the tenant.
-- no API role can read commercial tables directly.
