\set ON_ERROR_STOP on
DO $$
DECLARE
  v_count integer;
  v_id_a uuid;
  v_id_b uuid;
BEGIN
  SELECT count(*) INTO v_count FROM private.notification_delivery_ledger;
  IF v_count <> 2 THEN RAISE EXCEPTION 'expected two fan-out destinations, got %',v_count; END IF;

  BEGIN
    INSERT INTO private.notification_delivery_ledger(notification_id,channel,destination_hash)
    VALUES ('00000000-0000-4000-8000-000000000001','push',encode(digest('device-a','sha256'),'hex'));
    RAISE EXCEPTION 'duplicate destination key was accepted';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  SELECT id INTO v_id_a FROM private.notification_delivery_ledger
   WHERE destination_hash=encode(digest('device-a','sha256'),'hex');
  SELECT id INTO v_id_b FROM private.notification_delivery_ledger
   WHERE destination_hash=encode(digest('device-b','sha256'),'hex');

  UPDATE private.notification_delivery_ledger
     SET status='sent',sent_at=now(),provider_message_id='fake-provider-a'
   WHERE id=v_id_a AND status='pending';
  UPDATE private.notification_delivery_ledger
     SET status='failed',attempts=1,last_error='synthetic definite rejection'
   WHERE id=v_id_b AND status='pending';
  UPDATE private.notification_delivery_ledger
     SET status='pending',next_attempt_at=now() - interval '1 second'
   WHERE id=v_id_b AND status='failed' AND attempts < 5;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_a) <> 'sent'
     OR (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_b) <> 'pending' THEN
    RAISE EXCEPTION 'partial fan-out retry changed the already-sent destination';
  END IF;

  UPDATE private.notification_delivery_ledger SET status='sending',attempts=5 WHERE id=v_id_b;
  UPDATE private.notification_delivery_ledger
     SET status='failed',lease_until=NULL,last_error='max attempts reached'
   WHERE id=v_id_b AND status='sending' AND attempts >= 5;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_b) <> 'failed' THEN
    RAISE EXCEPTION 'attempt ceiling was not enforced';
  END IF;

  UPDATE private.notification_delivery_ledger
     SET status='sending',lease_until=now() - interval '1 minute'
   WHERE id=v_id_b;
  UPDATE private.notification_delivery_ledger
     SET status='unknown',lease_until=NULL,last_error='expired lease requires reconciliation'
   WHERE id=v_id_b AND status='sending' AND lease_until <= now();
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_b) <> 'unknown' THEN
    RAISE EXCEPTION 'expired ambiguous delivery was not quarantined';
  END IF;

  IF has_schema_privilege('anon','private','USAGE') THEN
    RAISE EXCEPTION 'private schema must not be usable by anon';
  END IF;
  IF NOT has_schema_privilege('authenticated','private','USAGE') THEN
    RAISE EXCEPTION 'fixture must mirror the hosted private-schema authenticated USAGE grant';
  END IF;
  IF has_table_privilege('anon','private.notification_delivery_ledger','SELECT')
     OR has_table_privilege('authenticated','private.notification_delivery_ledger','SELECT')
     OR has_table_privilege('anon','private.notification_delivery_ledger','INSERT')
     OR has_table_privilege('authenticated','private.notification_delivery_ledger','INSERT')
     OR has_table_privilege('anon','private.notification_delivery_ledger','UPDATE')
     OR has_table_privilege('authenticated','private.notification_delivery_ledger','UPDATE')
     OR has_table_privilege('anon','private.notification_delivery_ledger','DELETE')
     OR has_table_privilege('authenticated','private.notification_delivery_ledger','DELETE') THEN
    RAISE EXCEPTION 'end-user role can access notification delivery ledger rows';
  END IF;
  IF NOT has_table_privilege('service_role','private.notification_delivery_ledger','SELECT,INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'service_role lacks expected ledger privileges';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='private.notification_delivery_ledger'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled as defense in depth';
  END IF;

  -- Provider accepted, then DB acknowledgement failed: quarantine as unknown.
  INSERT INTO private.notification_delivery_ledger(
    id,notification_id,channel,destination_hash
  ) VALUES (
    '00000000-0000-4000-8000-000000000004',
    '00000000-0000-4000-8000-000000000004',
    'push',encode(digest('ack-failure-device','sha256'),'hex')
  );
  PERFORM private.claim_notification_delivery('00000000-0000-4000-8000-000000000004');
  PERFORM set_config('maaref.test_fail_sent_ack','on',true);
  BEGIN
    PERFORM private.mark_notification_delivery_sent(
      '00000000-0000-4000-8000-000000000004','fake-provider-accepted'
    );
  EXCEPTION WHEN raise_exception THEN
    NULL;
  END;
  PERFORM set_config('maaref.test_fail_sent_ack','off',true);
  IF (SELECT status FROM private.notification_delivery_ledger
       WHERE id='00000000-0000-4000-8000-000000000004') <> 'sending' THEN
    RAISE EXCEPTION 'failed acknowledgement unexpectedly changed durable state';
  END IF;
  IF NOT private.mark_notification_delivery_unknown(
       '00000000-0000-4000-8000-000000000004',
       'provider accepted; DB acknowledgement failed'
     ) THEN
    RAISE EXCEPTION 'could not quarantine accepted-but-unacknowledged delivery';
  END IF;
  IF (SELECT status FROM private.notification_delivery_ledger
       WHERE id='00000000-0000-4000-8000-000000000004') <> 'unknown' THEN
    RAISE EXCEPTION 'ambiguous accepted delivery was not quarantined';
  END IF;

  IF NOT (SELECT bool_and(length(destination_hash)=64 AND destination_hash ~ '^[0-9a-f]{64}$')
            FROM private.notification_delivery_ledger) THEN
    RAISE EXCEPTION 'destination digest is not a SHA-256 hex digest';
  END IF;
END $$;

INSERT INTO private.notification_delivery_ledger(id,notification_id,channel,destination_hash)
VALUES ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','whatsapp',encode(digest('phone-test-only','sha256'),'hex'));
\echo POSTGRES_LEDGER_ASSERTIONS_OK


DO $$
DECLARE
  v_rows integer;
  v_id uuid;
  v_hash text := encode(digest('rpc-adapter-device','sha256'),'hex');
  v_unknown_id uuid;
  v_unknown_hash text := encode(digest('rpc-adapter-unknown','sha256'),'hex');
  v_exhausted_id uuid;
  v_exhausted_hash text := encode(digest('rpc-adapter-exhausted','sha256'),'hex');
BEGIN
  IF has_function_privilege('anon','public.maaref_notification_delivery_enqueue(uuid,text,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','public.maaref_notification_delivery_enqueue(uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.maaref_notification_delivery_enqueue(uuid,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'ledger enqueue RPC execution grants are not service-role-only';
  END IF;

  SELECT count(*) INTO v_rows
    FROM public.maaref_notification_delivery_enqueue(
      '00000000-0000-4000-8000-000000000005',
      'push',
      jsonb_build_array(jsonb_build_object('destination_hash',v_hash))
    );
  IF v_rows <> 1 THEN RAISE EXCEPTION 'idempotent enqueue did not return one destination'; END IF;

  SELECT id INTO v_id FROM private.notification_delivery_ledger
   WHERE notification_id='00000000-0000-4000-8000-000000000005'
     AND channel='push' AND destination_hash=v_hash;
  IF NOT public.maaref_notification_delivery_claim(v_id,5) THEN
    RAISE EXCEPTION 'first atomic claim failed';
  END IF;
  IF public.maaref_notification_delivery_claim(v_id,5) THEN
    RAISE EXCEPTION 'duplicate claim was accepted while sending';
  END IF;
  IF NOT public.maaref_notification_delivery_mark_failed(v_id,'temporary explicit rejection',true,5) THEN
    RAISE EXCEPTION 'definite rejection was not persisted';
  END IF;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id) <> 'pending' THEN
    RAISE EXCEPTION 'retryable rejection did not return destination to pending';
  END IF;
  UPDATE private.notification_delivery_ledger SET next_attempt_at=clock_timestamp() - interval '1 second' WHERE id=v_id;
  IF NOT public.maaref_notification_delivery_claim(v_id,5) THEN
    RAISE EXCEPTION 'retry claim after due time failed';
  END IF;
  IF NOT public.maaref_notification_delivery_mark_sent(v_id,'fake-rpc-provider-id') THEN
    RAISE EXCEPTION 'sent acknowledgement failed';
  END IF;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id) <> 'sent' THEN
    RAISE EXCEPTION 'sent state was not durable';
  END IF;

  SELECT id INTO v_unknown_id
    FROM public.maaref_notification_delivery_enqueue(
      '00000000-0000-4000-8000-000000000006',
      'whatsapp',
      jsonb_build_array(jsonb_build_object('destination_hash',v_unknown_hash))
    );
  IF v_unknown_id IS NULL OR NOT public.maaref_notification_delivery_claim(v_unknown_id,5) THEN
    RAISE EXCEPTION 'unknown-outcome fixture could not claim destination';
  END IF;
  IF NOT public.maaref_notification_delivery_mark_unknown(v_unknown_id,'provider timeout') THEN
    RAISE EXCEPTION 'ambiguous outcome was not quarantined';
  END IF;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_unknown_id) <> 'unknown' THEN
    RAISE EXCEPTION 'unknown destination became retryable';
  END IF;

  SELECT id INTO v_exhausted_id
    FROM public.maaref_notification_delivery_enqueue(
      '00000000-0000-4000-8000-000000000007',
      'push',
      jsonb_build_array(jsonb_build_object('destination_hash',v_exhausted_hash))
    );
  UPDATE private.notification_delivery_ledger SET attempts=5
   WHERE id=v_exhausted_id AND status='pending';
  IF public.maaref_notification_delivery_claim(v_exhausted_id,5) THEN
    RAISE EXCEPTION 'destination at max attempts was claimed again';
  END IF;
END $$;


DO $$
DECLARE
  v_id uuid;
  v_changed integer;
  v_hash text := encode(digest('expired-lease-reconcile','sha256'),'hex');
BEGIN
  IF has_function_privilege('anon','public.maaref_notification_delivery_reconcile_expired(integer)','EXECUTE')
     OR has_function_privilege('authenticated','public.maaref_notification_delivery_reconcile_expired(integer)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.maaref_notification_delivery_reconcile_expired(integer)','EXECUTE') THEN
    RAISE EXCEPTION 'expired lease reconciliation RPC grants are not service-role-only';
  END IF;

  INSERT INTO private.notification_delivery_ledger(notification_id,channel,destination_hash,status,attempts,lease_until)
  VALUES ('00000000-0000-4000-8000-000000000008','push',v_hash,'sending',1,clock_timestamp()-interval '1 minute')
  RETURNING id INTO v_id;

  v_changed := public.maaref_notification_delivery_reconcile_expired(10);
  IF v_changed <> 1 THEN RAISE EXCEPTION 'expected one expired delivery lease to reconcile, got %',v_changed; END IF;
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id) <> 'unknown' THEN
    RAISE EXCEPTION 'expired delivery lease was not quarantined';
  END IF;
END $$;
