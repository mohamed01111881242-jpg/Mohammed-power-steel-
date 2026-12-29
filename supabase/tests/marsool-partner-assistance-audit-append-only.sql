-- Fail-closed and append-only guard for Marsool partner-assistance audit events.
DO $$
DECLARE
  v_rls boolean;
  v_trigger boolean;
  v_function text;
  v_privileges integer;
  v_policies integer;
  v_unique_idempotency boolean;
BEGIN
  IF to_regclass('public.marsool_partner_assistance_events') IS NULL THEN
    RAISE EXCEPTION 'Missing Marsool partner-assistance audit table';
  END IF;

  SELECT c.relrowsecurity INTO v_rls
  FROM pg_class c
  WHERE c.oid = 'public.marsool_partner_assistance_events'::regclass;
  IF v_rls IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Marsool assistance audit RLS must be enabled';
  END IF;

  SELECT count(*) INTO v_privileges
  FROM information_schema.table_privileges
  WHERE table_schema = 'public'
    AND table_name = 'marsool_partner_assistance_events'
    AND grantee IN ('anon', 'authenticated');
  IF v_privileges <> 0 THEN
    RAISE EXCEPTION 'Client roles must have no direct audit-table privileges';
  END IF;

  SELECT count(*) INTO v_policies
  FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename = 'marsool_partner_assistance_events';
  IF v_policies <> 0 THEN
    RAISE EXCEPTION 'Client-facing policies are not allowed on the audit table';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'marsool_partner_assistance_events'
      AND indexdef ILIKE '%UNIQUE%'
      AND indexdef ILIKE '%idempotency_key%'
  ) INTO v_unique_idempotency;
  IF NOT v_unique_idempotency THEN
    RAISE EXCEPTION 'Audit idempotency key must be unique';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = 'public.marsool_partner_assistance_events'::regclass
      AND tgname = 'marsool_partner_assistance_events_append_only'
      AND NOT tgisinternal
      AND (tgtype & 16) = 16
      AND (tgtype & 8) = 8
      AND tgenabled <> 'D'
  ) INTO v_trigger;
  IF NOT v_trigger THEN
    RAISE EXCEPTION 'Append-only UPDATE/DELETE trigger is missing or disabled';
  END IF;

  SELECT pg_get_functiondef('private.reject_marsool_assistance_event_mutation()'::regprocedure)
    INTO v_function;
  IF v_function NOT ILIKE '%RAISE EXCEPTION%'
     OR v_function NOT ILIKE '%append-only%' THEN
    RAISE EXCEPTION 'Append-only trigger function does not reject mutations';
  END IF;
END;
$$;
