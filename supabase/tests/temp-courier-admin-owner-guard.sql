-- Disposable local PostgreSQL only. Verify RPC ACLs and real owner/non-owner behavior.
\set ON_ERROR_STOP on
BEGIN;

DO $catalog$
DECLARE
  v_signature text;
  v_oid regprocedure;
  v_definition text;
  v_config text[];
  v_public_exec boolean;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.admin_list_temp_courier_bookings()',
    'public.admin_list_temp_courier_incidents()',
    'public.admin_resolve_temp_courier_incident(uuid,text,text)'
  ] LOOP
    v_oid := to_regprocedure(v_signature);
    IF v_oid IS NULL THEN RAISE EXCEPTION 'Missing expected RPC: %', v_signature; END IF;
    SELECT pg_get_functiondef(p.oid), p.proconfig INTO v_definition, v_config
    FROM pg_proc p WHERE p.oid = v_oid;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_oid) THEN
      RAISE EXCEPTION 'Expected SECURITY DEFINER: %', v_signature;
    END IF;
    IF NOT coalesce(v_config @> ARRAY['search_path='] OR v_config @> ARRAY['search_path=""'], false) THEN
      RAISE EXCEPTION 'Expected empty fixed search_path: % config=%', v_signature, v_config;
    END IF;
    IF position('private.is_platform_admin()' in v_definition) = 0 THEN
      RAISE EXCEPTION 'Canonical platform-admin helper missing: %', v_signature;
    END IF;
    IF position('mohamed01111881242@gmail.com' in v_definition) > 0 THEN
      RAISE EXCEPTION 'Hard-coded owner email remains in: %', v_signature;
    END IF;
    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'Anonymous EXECUTE must remain denied: %', v_signature;
    END IF;
    IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'Expected authenticated and service_role grants: %', v_signature;
    END IF;
    SELECT EXISTS (
      SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
    ) INTO v_public_exec FROM pg_proc p WHERE p.oid = v_oid;
    IF v_public_exec THEN RAISE EXCEPTION 'PUBLIC EXECUTE must remain denied: %', v_signature; END IF;
  END LOOP;
END
$catalog$;

INSERT INTO auth.users(
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) VALUES
(
  'a2000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','courier-admin-nonowner@example.invalid','',
  now(),'{}'::jsonb,'{}'::jsonb,now(),now()
),
(
  'a2000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','mohamed01111881242@gmail.com','',
  now(),'{}'::jsonb,'{}'::jsonb,now(),now()
)
ON CONFLICT(id) DO NOTHING;

INSERT INTO public.platform_admins(user_id,note)
VALUES ('a2000000-0000-4000-8000-000000000002','Disposable temporary-courier owner-guard test')
ON CONFLICT(user_id) DO NOTHING;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','a2000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims',
  '{"sub":"a2000000-0000-4000-8000-000000000001","email":"courier-admin-nonowner@example.invalid","role":"authenticated"}',true);

DO $non_owner$
DECLARE v_denied boolean;
BEGIN
  v_denied := false;
  BEGIN PERFORM * FROM public.admin_list_temp_courier_bookings();
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied := true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Non-owner unexpectedly read temporary courier bookings'; END IF;

  v_denied := false;
  BEGIN PERFORM * FROM public.admin_list_temp_courier_incidents();
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied := true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Non-owner unexpectedly read temporary courier incidents'; END IF;

  v_denied := false;
  BEGIN PERFORM public.admin_resolve_temp_courier_incident(
    'a2000000-0000-4000-8000-000000000099','reject','negative test'
  );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied := true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Non-owner unexpectedly reached incident resolution'; END IF;
END
$non_owner$;

SELECT set_config('request.jwt.claim.sub','a2000000-0000-4000-8000-000000000002',true);
SELECT set_config('request.jwt.claims',
  '{"sub":"a2000000-0000-4000-8000-000000000002","email":"mohamed01111881242@gmail.com","role":"authenticated"}',true);

DO $owner$
DECLARE v_passed_owner_guard boolean := false;
BEGIN
  PERFORM * FROM public.admin_list_temp_courier_bookings();
  PERFORM * FROM public.admin_list_temp_courier_incidents();
  BEGIN
    PERFORM public.admin_resolve_temp_courier_incident(
      'a2000000-0000-4000-8000-000000000099','reject','positive auth test'
    );
  EXCEPTION WHEN OTHERS THEN
    v_passed_owner_guard := SQLERRM = 'الاعتراض غير موجود أو تمت مراجعته';
  END;
  IF NOT v_passed_owner_guard THEN
    RAISE EXCEPTION 'Owner did not pass authorization before the expected missing-incident check';
  END IF;
END
$owner$;

RESET ROLE;
ROLLBACK;
