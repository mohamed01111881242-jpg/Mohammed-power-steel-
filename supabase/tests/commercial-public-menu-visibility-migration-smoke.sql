-- Smoke-test the exact commercial public menu visibility migration against
-- disposable function stubs with the same signatures and source patterns.
-- This validates the migration's pg_get_functiondef/regexp_replace patch only.
\set ON_ERROR_STOP on

CREATE OR REPLACE FUNCTION public.commercial_tenant_create_branch(uuid,uuid,text,text,text)
RETURNS uuid
LANGUAGE plpgsql
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM public.organizations o WHERE o.account_type = 'restaurant') THEN
    RETURN gen_random_uuid();
  END IF;
  RETURN gen_random_uuid();
END;
$function$;

CREATE OR REPLACE FUNCTION public.commercial_tenant_set_publication(uuid,boolean)
RETURNS void
LANGUAGE plpgsql
AS $function$
BEGIN
  PERFORM 1 FROM public.organizations o
  WHERE o.account_type = 'restaurant' AND o.is_listed = true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.commercial_public_tenant_storefront(text,text)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
BEGIN
  PERFORM 1 FROM public.organizations o
  WHERE o.account_type = 'restaurant' AND o.is_listed = true;
  RETURN '{}'::jsonb;
END;
$function$;

\ir ../migrations/20261223120000_commercial_public_menu_unit_visibility_fix.sql

DO $assert$
DECLARE
  v_branch text;
  v_publication text;
  v_storefront text;
BEGIN
  SELECT pg_get_functiondef('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)'::regprocedure)
    INTO v_branch;
  SELECT pg_get_functiondef('public.commercial_tenant_set_publication(uuid,boolean)'::regprocedure)
    INTO v_publication;
  SELECT pg_get_functiondef('public.commercial_public_tenant_storefront(text,text)'::regprocedure)
    INTO v_storefront;

  IF position('o.account_type in (''company'', ''restaurant'')' in v_branch)=0 THEN
    RAISE EXCEPTION 'branch RPC account_type patch missing';
  END IF;
  IF position('o.account_type in (''company'', ''restaurant'')' in v_publication)=0
     OR position('o.is_listed = true' in v_publication)>0 THEN
    RAISE EXCEPTION 'publication RPC patch incomplete';
  END IF;
  IF position('o.account_type in (''company'', ''restaurant'')' in v_storefront)=0
     OR position('o.is_listed = true' in v_storefront)>0 THEN
    RAISE EXCEPTION 'storefront RPC patch incomplete';
  END IF;
END
$assert$;

DROP FUNCTION public.commercial_tenant_create_branch(uuid,uuid,text,text,text);
DROP FUNCTION public.commercial_tenant_set_publication(uuid,boolean);
DROP FUNCTION public.commercial_public_tenant_storefront(text,text);
