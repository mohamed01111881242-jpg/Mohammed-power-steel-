-- Verify the public menu visibility migration result after the isolated replay.
-- The migration is intentionally not re-run here: it is a one-time source patch that
-- raises if its expected pre-patch predicates are absent on an already-patched function.
\\set ON_ERROR_STOP on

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
