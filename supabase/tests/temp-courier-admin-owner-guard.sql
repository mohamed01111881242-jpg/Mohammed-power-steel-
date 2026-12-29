\set ON_ERROR_STOP on

CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE SCHEMA auth;
CREATE SCHEMA private;
GRANT USAGE ON SCHEMA private, auth TO authenticated;

CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;

CREATE TABLE public.platform_admins(user_id uuid PRIMARY KEY);
CREATE TABLE public.maaref_temp_courier_bookings(
  id uuid PRIMARY KEY, title text, city text, area text, status text,
  starts_at timestamptz, ends_at timestamptz, requester_kind text,
  requester_user_id uuid, selected_courier_user_id uuid,
  accepted_amount_egp numeric, created_at timestamptz DEFAULT now()
);
CREATE TABLE public.maaref_temp_courier_applications(id uuid PRIMARY KEY, booking_id uuid);
CREATE TABLE public.maaref_temp_courier_incidents(id uuid PRIMARY KEY, booking_id uuid, status text);

CREATE OR REPLACE FUNCTION private.is_platform_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  SELECT lower(coalesce((SELECT auth.jwt()->>'email'),''))='mohamed01111881242@gmail.com'
    AND EXISTS(SELECT 1 FROM public.platform_admins a WHERE a.user_id=(SELECT auth.uid()));
$$;

INSERT INTO public.maaref_temp_courier_bookings(
 id,title,city,area,status,requester_kind,requester_user_id,accepted_amount_egp
) VALUES (
 '30000000-0000-4000-8000-000000000001','Fixture booking','Obour','Obour','open',
 'customer','20000000-0000-4000-8000-000000000001',100
);

\i supabase/migrations/20261229133000_harden_temp_courier_admin_list_owner_guard.sql

-- A forged/matching owner email without platform_admins membership must fail.
SET ROLE authenticated;
DO $test$
DECLARE v_denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
  PERFORM set_config('request.jwt.claims',
    '{"sub":"10000000-0000-4000-8000-000000000001","email":"mohamed01111881242@gmail.com","role":"authenticated"}',false);
  BEGIN
    PERFORM * FROM public.admin_list_temp_courier_bookings();
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'email-only identity unexpectedly passed the canonical owner guard';
  END IF;
END
$test$;
RESET ROLE;

-- A matching owner email plus an actual platform_admins membership is allowed.
INSERT INTO public.platform_admins(user_id)
VALUES ('10000000-0000-4000-8000-000000000005');
SET ROLE authenticated;
DO $test$
DECLARE v_count integer;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',false);
  PERFORM set_config('request.jwt.claims',
    '{"sub":"10000000-0000-4000-8000-000000000005","email":"mohamed01111881242@gmail.com","role":"authenticated"}',false);
  SELECT count(*) INTO v_count FROM public.admin_list_temp_courier_bookings();
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'registered platform owner should read the fixture booking';
  END IF;
END
$test$;
RESET ROLE;

\echo 'Temporary courier admin owner-guard regression checks passed.'
