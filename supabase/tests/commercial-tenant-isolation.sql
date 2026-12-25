-- Disposable local PostgreSQL only. Cross-tenant and team-role isolation tests.
\set ON_ERROR_STOP on
BEGIN;

INSERT INTO auth.users(
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) VALUES
('b3000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tenant-a-owner@example.invalid','',now(),'{}','{}',now(),now()),
('b3000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tenant-b-owner@example.invalid','',now(),'{}','{}',now(),now()),
('b3000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tenant-a-invitee@example.invalid','',now(),'{}','{}',now(),now()),
('b3000000-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tenant-a-admin@example.invalid','',now(),'{}','{}',now(),now()),
('b3000000-0000-4000-8000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tenant-a-second-invitee@example.invalid','',now(),'{}','{}',now(),now())
ON CONFLICT(id) DO NOTHING;

INSERT INTO commercial.business_tenants(id,display_name,source_type,created_by,status)
VALUES
('b3100000-0000-4000-8000-000000000001','Disposable Tenant A','direct','b3000000-0000-4000-8000-000000000001','active'),
('b3100000-0000-4000-8000-000000000002','Disposable Tenant B','direct','b3000000-0000-4000-8000-000000000002','active');

INSERT INTO commercial.tenant_memberships(id,tenant_id,user_id,member_role,membership_status,activated_at)
VALUES
('b3200000-0000-4000-8000-000000000001','b3100000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001','owner','active',now()),
('b3200000-0000-4000-8000-000000000002','b3100000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000002','owner','active',now()),
('b3200000-0000-4000-8000-000000000004','b3100000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000004','admin','active',now());

INSERT INTO commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed,updated_by)
VALUES
('tenant','b3100000-0000-4000-8000-000000000001','tenant.view_dashboard',true,'b3000000-0000-4000-8000-000000000001'),
('tenant','b3100000-0000-4000-8000-000000000002','tenant.view_dashboard',true,'b3000000-0000-4000-8000-000000000002'),
('tenant','b3100000-0000-4000-8000-000000000001','tenant.manage_members',true,'b3000000-0000-4000-8000-000000000001'),
('tenant','b3100000-0000-4000-8000-000000000002','tenant.manage_members',true,'b3000000-0000-4000-8000-000000000002')
ON CONFLICT(scope_type,scope_id,capability_key) DO UPDATE SET is_allowed=excluded.is_allowed,updated_by=excluded.updated_by,updated_at=now();

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000001","email":"tenant-a-owner@example.invalid","role":"authenticated"}',true);

DO $tenant_a$
DECLARE v_companies jsonb; v_member_id uuid; v_denied boolean;
BEGIN
  IF public.commercial_tenant_dashboard('b3100000-0000-4000-8000-000000000001')->>'tenant_id'
     <> 'b3100000-0000-4000-8000-000000000001' THEN
    RAISE EXCEPTION 'Tenant A owner received an unexpected dashboard identity';
  END IF;

  v_companies := public.commercial_tenant_my_companies();
  IF NOT (v_companies @> '[{"tenant_id":"b3100000-0000-4000-8000-000000000001"}]'::jsonb)
     OR v_companies @> '[{"tenant_id":"b3100000-0000-4000-8000-000000000002"}]'::jsonb THEN
    RAISE EXCEPTION 'Tenant membership listing crossed tenant boundary: %',v_companies;
  END IF;

  v_denied:=false;
  BEGIN PERFORM public.commercial_tenant_dashboard('b3100000-0000-4000-8000-000000000002');
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant A owner read Tenant B dashboard'; END IF;

  v_denied:=false;
  BEGIN PERFORM public.commercial_tenant_team_dashboard('b3100000-0000-4000-8000-000000000002');
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant A owner read Tenant B team'; END IF;

  v_member_id:=public.commercial_tenant_invite_member(
    'b3100000-0000-4000-8000-000000000001','tenant-a-invitee@example.invalid','member'
  );
  IF v_member_id IS NULL THEN RAISE EXCEPTION 'Tenant A invitation was not created'; END IF;

  v_denied:=false;
  BEGIN
    PERFORM public.commercial_tenant_update_member(
      'b3100000-0000-4000-8000-000000000002',v_member_id,'member','suspended'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Cross-tenant membership update was accepted'; END IF;
END
$tenant_a$;

-- A Tenant B owner must not accept an invitation addressed to a Tenant A user.
SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000002","email":"tenant-b-owner@example.invalid","role":"authenticated"}',true);
DO $tenant_b$
DECLARE v_denied boolean:=false;
BEGIN
  BEGIN PERFORM public.commercial_tenant_team_dashboard('b3100000-0000-4000-8000-000000000001');
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant B owner read Tenant A team'; END IF;
  v_denied:=false;
  BEGIN PERFORM public.commercial_tenant_accept_member_invitation('b3100000-0000-4000-8000-000000000001');
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant B owner accepted a Tenant A invitation'; END IF;
END
$tenant_b$;

-- Invitee can accept only their own invitation for the addressed tenant.
SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000003',true);
SELECT set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000003","email":"tenant-a-invitee@example.invalid","role":"authenticated"}',true);
SELECT public.commercial_tenant_accept_member_invitation('b3100000-0000-4000-8000-000000000001');

-- Verify the resulting row as the privileged test runner; the application role
-- intentionally has no direct USAGE on the commercial schema.
RESET ROLE;
DO $accepted$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM commercial.tenant_memberships
    WHERE tenant_id='b3100000-0000-4000-8000-000000000001'
      AND user_id='b3000000-0000-4000-8000-000000000003'
      AND membership_status='active' AND member_role='member'
  ) THEN RAISE EXCEPTION 'Invitee membership did not become active in Tenant A'; END IF;
  IF EXISTS (
    SELECT 1 FROM commercial.tenant_memberships
    WHERE tenant_id='b3100000-0000-4000-8000-000000000002'
      AND user_id='b3000000-0000-4000-8000-000000000003'
  ) THEN RAISE EXCEPTION 'Tenant A invitee acquired unintended Tenant B membership'; END IF;
END
$accepted$;

-- A tenant administrator may invite members, but may not grant admin privileges.
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000004',true);
SELECT set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000004","email":"tenant-a-admin@example.invalid","role":"authenticated"}',true);
DO $admin$
DECLARE v_denied boolean:=false;
BEGIN
  BEGIN
    PERFORM public.commercial_tenant_invite_member(
      'b3100000-0000-4000-8000-000000000001','tenant-a-second-invitee@example.invalid','admin'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_denied:=true; END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant admin was allowed to appoint another admin'; END IF;
END
$admin$;

RESET ROLE;
ROLLBACK;
