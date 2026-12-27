\\set ON_ERROR_STOP on

-- Disposable tenant boundary test for per-organization delivery pricing.
INSERT INTO auth.users(id) VALUES
 ('b1000000-0000-4000-8000-000000000001'),
 ('b1000000-0000-4000-8000-000000000002')
ON CONFLICT(id) DO NOTHING;

INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('b2000000-0000-4000-8000-000000000001','Pricing Tenant Restaurant A','restaurant','b1000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('b2000000-0000-4000-8000-000000000002','Pricing Tenant Restaurant B','restaurant','b1000000-0000-4000-8000-000000000002',true,'القاهرة')
ON CONFLICT(id) DO NOTHING;

INSERT INTO public.memberships(organization_id,user_id,member_role) VALUES
 ('b2000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','owner'),
 ('b2000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000002','owner')
ON CONFLICT DO NOTHING;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',false);

DO $tenant_a$
DECLARE v_version integer; v_count integer; v_base integer; v_denied boolean:=false;
BEGIN
  v_version:=public.save_organization_delivery_pricing_policy(
    'b2000000-0000-4000-8000-000000000001',true,1600,2,450,1600,5000,25
  );
  IF v_version<>1 THEN RAISE EXCEPTION 'First policy version expected 1, got %',v_version; END IF;

  v_version:=public.save_organization_delivery_pricing_policy(
    'b2000000-0000-4000-8000-000000000001',true,1800,2,450,1600,5000,25
  );
  IF v_version<>2 THEN RAISE EXCEPTION 'Policy update must increment version to 2, got %',v_version; END IF;

  SELECT count(*),max(base_fee_piasters) INTO v_count,v_base
  FROM public.get_organization_delivery_pricing_policy('b2000000-0000-4000-8000-000000000001');
  IF v_count<>1 OR v_base<>1800 THEN
    RAISE EXCEPTION 'Tenant A did not read its own latest pricing policy';
  END IF;

  SELECT count(*) INTO v_count FROM public.organization_delivery_pricing_policies;
  IF v_count<>1 THEN RAISE EXCEPTION 'RLS should expose only tenant A policy, got % rows',v_count; END IF;

  BEGIN
    PERFORM * FROM public.get_organization_delivery_pricing_policy('b2000000-0000-4000-8000-000000000002');
  EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant A unexpectedly read tenant B pricing'; END IF;

  v_denied:=false;
  BEGIN
    PERFORM public.save_organization_delivery_pricing_policy(
      'b2000000-0000-4000-8000-000000000002',true,1000,1,100,1000,5000,10
    );
  EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant A unexpectedly changed tenant B pricing'; END IF;

  v_denied:=false;
  BEGIN
    PERFORM public.save_organization_delivery_pricing_policy(
      'b2000000-0000-4000-8000-000000000001',true,1000,1,100,2000,1500,10
    );
  EXCEPTION WHEN invalid_parameter_value THEN v_denied:=true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Invalid maximum/minimum fee bounds were accepted'; END IF;
END
$tenant_a$;

SELECT set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',false);
DO $tenant_b$
DECLARE v_count integer;
BEGIN
  SELECT count(*) INTO v_count
  FROM public.get_organization_delivery_pricing_policy('b2000000-0000-4000-8000-000000000002');
  IF v_count<>0 THEN RAISE EXCEPTION 'Tenant B must not inherit tenant A policy'; END IF;
  PERFORM public.save_organization_delivery_pricing_policy(
    'b2000000-0000-4000-8000-000000000002',true,2200,3,500,1800,6000,30
  );
  SELECT count(*) INTO v_count FROM public.organization_delivery_pricing_policies;
  IF v_count<>1 THEN RAISE EXCEPTION 'Tenant B RLS should expose only its own policy'; END IF;
END
$tenant_b$;

RESET ROLE;
\\echo 'Organization delivery pricing policy passed: scoped read/write, RLS isolation, versioning, and bounds'
