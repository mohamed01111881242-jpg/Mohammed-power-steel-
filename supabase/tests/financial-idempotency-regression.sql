-- Runs only after applying the v2 proposal to the disposable fixture database.
DO $$
DECLARE
  v_a bigint;
  v_b bigint;
  v_count integer;
  v_uuid_a uuid;
  v_uuid_b uuid;
  v_failed boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
  PERFORM set_config('test.platform_admin','true',false);

  v_a := public.commercial_owner_confirm_central_payment_v2(
    '30000000-0000-4000-8000-000000000001',250,
    '50000000-0000-4000-8000-000000000001', 'BANK-REF-1');
  v_b := public.commercial_owner_confirm_central_payment_v2(
    '30000000-0000-4000-8000-000000000001',250,
    '50000000-0000-4000-8000-000000000001', 'BANK-REF-1');
  IF v_a<>v_b THEN RAISE EXCEPTION 'central sequential retry returned different IDs'; END IF;
  SELECT count(*) INTO v_count FROM commercial.financial_ledger
   WHERE invoice_id='30000000-0000-4000-8000-000000000001' AND event_type='central_payment_confirmed';
  IF v_count<>1 THEN RAISE EXCEPTION 'central retry created % ledger rows, expected 1',v_count; END IF;

  BEGIN
    PERFORM public.commercial_owner_confirm_central_payment_v2(
      '30000000-0000-4000-8000-000000000001',251,
      '50000000-0000-4000-8000-000000000001', 'BANK-REF-1');
    RAISE EXCEPTION 'central payload mismatch unexpectedly succeeded';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  SELECT count(*) INTO v_count FROM commercial.financial_ledger
   WHERE invoice_id='30000000-0000-4000-8000-000000000001' AND event_type='central_payment_confirmed';
  IF v_count<>1 THEN RAISE EXCEPTION 'central payload mismatch created extra ledger row'; END IF;

  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  v_uuid_a := public.commercial_reseller_report_remittance_v2(
    '30000000-0000-4000-8000-000000000002',100,
    '50000000-0000-4000-8000-000000000002', 'WIRE-REF-1');
  UPDATE commercial.resellers SET status='suspended'
   WHERE id='20000000-0000-4000-8000-000000000001';
  v_uuid_b := public.commercial_reseller_report_remittance_v2(
    '30000000-0000-4000-8000-000000000002',100,
    '50000000-0000-4000-8000-000000000002', 'WIRE-REF-1');
  UPDATE commercial.resellers SET status='active'
   WHERE id='20000000-0000-4000-8000-000000000001';
  IF v_uuid_a<>v_uuid_b THEN RAISE EXCEPTION 'remittance sequential retry returned different IDs'; END IF;
  SELECT count(*) INTO v_count FROM commercial.settlement_records
   WHERE invoice_id='30000000-0000-4000-8000-000000000002';
  IF v_count<>1 THEN RAISE EXCEPTION 'remittance retry created % settlement rows, expected 1',v_count; END IF;
  SELECT count(*) INTO v_count FROM commercial.financial_ledger
   WHERE invoice_id='30000000-0000-4000-8000-000000000002' AND event_type='reseller_remittance_reported';
  IF v_count<>1 THEN RAISE EXCEPTION 'remittance retry created % ledger rows, expected 1',v_count; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.commercial_reseller_report_remittance_v2(
      '30000000-0000-4000-8000-000000000002',101,
      '50000000-0000-4000-8000-000000000002', 'WIRE-REF-1');
  EXCEPTION WHEN SQLSTATE '22023' THEN
    v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'remittance payload mismatch was not rejected'; END IF;

  -- Central payment cap and void-invoice rejection.
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_owner_confirm_central_payment_v2(
      '30000000-0000-4000-8000-000000000001',751,
      '50000000-0000-4000-8000-000000000005', 'OVER-CAP');
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'central payment over invoice cap was accepted'; END IF;

  UPDATE commercial.invoices SET status='void'
   WHERE id='30000000-0000-4000-8000-000000000001';
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_owner_confirm_central_payment_v2(
      '30000000-0000-4000-8000-000000000001',1,
      '50000000-0000-4000-8000-000000000006', 'VOID-CENTRAL');
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'central payment on void invoice was accepted'; END IF;

  -- Reseller remittance cap and void-invoice rejection.
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_reseller_report_remittance_v2(
      '30000000-0000-4000-8000-000000000002',701,
      '50000000-0000-4000-8000-000000000007', 'OVER-DUE');
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'reseller remittance over Maaref due cap was accepted'; END IF;

  UPDATE commercial.invoices SET status='void'
   WHERE id='30000000-0000-4000-8000-000000000002';
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_reseller_report_remittance_v2(
      '30000000-0000-4000-8000-000000000002',1,
      '50000000-0000-4000-8000-000000000008', 'VOID-REMITTANCE');
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'remittance on void invoice was accepted'; END IF;

  IF has_function_privilege('anon','public.commercial_owner_confirm_central_payment_v2(uuid,numeric,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has central v2 EXECUTE';
  END IF;
  IF NOT has_function_privilege('authenticated','public.commercial_owner_confirm_central_payment_v2(uuid,numeric,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated is missing central v2 EXECUTE';
  END IF;
  IF has_function_privilege('anon','public.commercial_reseller_report_remittance_v2(uuid,numeric,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has reseller v2 EXECUTE';
  END IF;
  IF NOT has_function_privilege('authenticated','public.commercial_reseller_report_remittance_v2(uuid,numeric,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated is missing reseller v2 EXECUTE';
  END IF;
  -- Inject a ledger write failure and prove the idempotency reservation and business row roll back.
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
  PERFORM set_config('test.platform_admin','true',false);
  PERFORM set_config('test.fail_financial_ledger','true',false);
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_owner_confirm_central_payment_v2(
      '30000000-0000-4000-8000-000000000003',10,
      '50000000-0000-4000-8000-000000000011','ROLLBACK-CENTRAL');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'injected financial ledger insert failure' THEN RAISE; END IF;
    v_failed:=true;
  END;
  PERFORM set_config('test.fail_financial_ledger','false',false);
  IF NOT v_failed THEN RAISE EXCEPTION 'central ledger failure injection did not fire'; END IF;
  IF EXISTS(
    SELECT 1 FROM commercial.financial_mutation_requests
    WHERE actor_user_id='10000000-0000-4000-8000-000000000001'
      AND operation_key='central_payment_confirm_v2'
      AND idempotency_key='50000000-0000-4000-8000-000000000011'
  ) OR EXISTS(
    SELECT 1 FROM commercial.financial_ledger
    WHERE invoice_id='30000000-0000-4000-8000-000000000003'
      AND event_type='central_payment_confirmed'
  ) THEN
    RAISE EXCEPTION 'central ledger failure left an idempotency or ledger side effect';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  PERFORM set_config('test.fail_financial_ledger','true',false);
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_reseller_report_remittance_v2(
      '30000000-0000-4000-8000-000000000004',10,
      '50000000-0000-4000-8000-000000000012','ROLLBACK-REMITTANCE');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'injected financial ledger insert failure' THEN RAISE; END IF;
    v_failed:=true;
  END;
  PERFORM set_config('test.fail_financial_ledger','false',false);
  IF NOT v_failed THEN RAISE EXCEPTION 'reseller ledger failure injection did not fire'; END IF;
  IF EXISTS(
    SELECT 1 FROM commercial.financial_mutation_requests
    WHERE actor_user_id='10000000-0000-4000-8000-000000000002'
      AND operation_key='reseller_remittance_report_v2'
      AND idempotency_key='50000000-0000-4000-8000-000000000012'
  ) OR EXISTS(
    SELECT 1 FROM commercial.settlement_records
    WHERE invoice_id='30000000-0000-4000-8000-000000000004'
  ) OR EXISTS(
    SELECT 1 FROM commercial.financial_ledger
    WHERE invoice_id='30000000-0000-4000-8000-000000000004'
      AND event_type='reseller_remittance_reported'
  ) THEN
    RAISE EXCEPTION 'reseller ledger failure left an idempotency, settlement, or ledger side effect';
  END IF;

  RAISE NOTICE 'sequential retry, payload mismatch, caps, void-invoice rejection, and ACL tests passed';
END $$;


-- Legacy RPC void-invoice guard regression. The v2 proposal intentionally leaves
-- these old callable entry points in place until all callers are migrated.
DO $$
DECLARE
  v_settlement_id uuid;
  v_report_id uuid := '70000000-0000-4000-8000-000000000001';
  v_failed boolean;
  v_status text;
BEGIN
  SELECT result_entity_id::uuid INTO v_settlement_id
  FROM commercial.financial_mutation_requests
  WHERE actor_user_id='10000000-0000-4000-8000-000000000002'
    AND operation_key='reseller_remittance_report_v2'
    AND idempotency_key='50000000-0000-4000-8000-000000000002';
  IF v_settlement_id IS NULL THEN
    RAISE EXCEPTION 'expected pending v2 remittance fixture was not created';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_reseller_report_remittance(
      '30000000-0000-4000-8000-000000000002',1::numeric,'VOID-LEGACY-REMITTANCE');
  EXCEPTION WHEN SQLSTATE '22023' THEN
    v_failed:=true;
  END;
  IF NOT v_failed THEN
    RAISE EXCEPTION 'legacy reseller remittance RPC accepted a void invoice';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
  PERFORM set_config('test.platform_admin','true',false);
  v_failed:=false;
  BEGIN
    PERFORM public.commercial_owner_review_remittance(v_settlement_id,'confirm','must reject void invoice');
  EXCEPTION WHEN SQLSTATE '22023' THEN
    v_failed:=true;
  END;
  IF NOT v_failed THEN
    RAISE EXCEPTION 'legacy remittance review confirmed a void invoice';
  END IF;

  PERFORM public.commercial_owner_review_remittance(v_settlement_id,'reject','close pending report for void invoice');
  SELECT status INTO v_status FROM commercial.settlement_records WHERE id=v_settlement_id;
  IF v_status<>'rejected' THEN
    RAISE EXCEPTION 'pending remittance against void invoice could not be rejected';
  END IF;
  IF EXISTS(
    SELECT 1 FROM commercial.financial_ledger
    WHERE invoice_id='30000000-0000-4000-8000-000000000002'
      AND event_type='reseller_remittance_confirmed'
  ) THEN
    RAISE EXCEPTION 'void invoice remittance was recorded as confirmed';
  END IF;

  UPDATE commercial.invoices SET status='void'
  WHERE id='30000000-0000-4000-8000-000000000004';
  INSERT INTO commercial.collection_reports(
    id,invoice_id,reseller_id,reported_amount,currency,status,reported_by
  ) VALUES (
    v_report_id,'30000000-0000-4000-8000-000000000004',
    '20000000-0000-4000-8000-000000000001',100,'EGP','reported',
    '10000000-0000-4000-8000-000000000002'
  );

  v_failed:=false;
  BEGIN
    PERFORM public.commercial_owner_review_collection_report(v_report_id,'verify','must reject void invoice');
  EXCEPTION WHEN SQLSTATE '22023' THEN
    v_failed:=true;
  END;
  IF NOT v_failed THEN
    RAISE EXCEPTION 'legacy collection report review verified a void invoice';
  END IF;

  PERFORM public.commercial_owner_review_collection_report(v_report_id,'reject','close pending report for void invoice');
  SELECT status INTO v_status FROM commercial.collection_reports WHERE id=v_report_id;
  IF v_status<>'rejected' THEN
    RAISE EXCEPTION 'pending collection report against void invoice could not be rejected';
  END IF;
  IF EXISTS(
    SELECT 1 FROM commercial.financial_ledger
    WHERE invoice_id='30000000-0000-4000-8000-000000000004'
      AND event_type='reseller_collection_verified'
  ) THEN
    RAISE EXCEPTION 'void invoice collection report was recorded as verified';
  END IF;

  IF has_function_privilege('anon','public.commercial_reseller_report_remittance(uuid,numeric,text)','EXECUTE')
     OR has_function_privilege('anon','public.commercial_owner_review_remittance(uuid,text,text)','EXECUTE')
     OR has_function_privilege('anon','public.commercial_owner_review_collection_report(uuid,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has a legacy financial mutation RPC grant';
  END IF;
  IF NOT has_function_privilege('authenticated','public.commercial_reseller_report_remittance(uuid,numeric,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.commercial_owner_review_remittance(uuid,text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.commercial_owner_review_collection_report(uuid,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated lost an existing legacy financial RPC grant';
  END IF;
  IF NOT has_function_privilege('service_role','public.commercial_reseller_report_remittance(uuid,numeric,text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.commercial_owner_review_remittance(uuid,text,text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.commercial_owner_review_collection_report(uuid,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'service_role lost an existing legacy financial RPC grant';
  END IF;
  RAISE NOTICE 'legacy void invoice guard: remittance create/confirm and collection verify denied; pending reports can be rejected';
END $$;
