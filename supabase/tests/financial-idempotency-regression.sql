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
  RAISE NOTICE 'sequential retry, payload mismatch, caps, void-invoice rejection, and ACL tests passed';
END $$;
