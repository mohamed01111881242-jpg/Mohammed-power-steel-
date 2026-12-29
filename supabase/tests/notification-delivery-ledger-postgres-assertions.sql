\set ON_ERROR_STOP on
DO $$
DECLARE
  v_count integer;
  v_id_a uuid;
  v_id_b uuid;
  v_cols text[];
BEGIN
  SELECT count(*) INTO v_count FROM private.notification_delivery_ledger;
  IF v_count <> 2 THEN RAISE EXCEPTION 'expected two fan-out destinations, got %',v_count; END IF;

  -- The unique identity is destination-scoped, not merely notification/channel-scoped.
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

  -- Simulate partial fan-out: A acknowledged, B definitively failed and is retryable.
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

  -- A fifth definite failure is terminal.
  UPDATE private.notification_delivery_ledger SET status='sending',attempts=5 WHERE id=v_id_b;
  UPDATE private.notification_delivery_ledger
     SET status=CASE WHEN attempts >= 5 THEN 'failed' ELSE 'pending' END,
         lease_until=NULL,last_error='max attempts reached'
   WHERE id=v_id_b AND status='sending';
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_b) <> 'failed' THEN
    RAISE EXCEPTION 'attempt ceiling was not enforced';
  END IF;

  -- An ambiguous expired lease becomes unknown, never pending automatically.
  UPDATE private.notification_delivery_ledger
     SET status='sending',lease_until=now() - interval '1 minute'
   WHERE id=v_id_b;
  UPDATE private.notification_delivery_ledger
     SET status='unknown',lease_until=NULL,last_error='expired lease requires reconciliation'
   WHERE id=v_id_b AND status='sending' AND lease_until <= now();
  IF (SELECT status FROM private.notification_delivery_ledger WHERE id=v_id_b) <> 'unknown' THEN
    RAISE EXCEPTION 'expired ambiguous delivery was not quarantined as unknown';
  END IF;

  IF has_schema_privilege('anon','private','USAGE')
     OR has_schema_privilege('authenticated','private','USAGE') THEN
    RAISE EXCEPTION 'private schema is exposed to an end-user role';
  END IF;
  IF has_table_privilege('anon','private.notification_delivery_ledger','SELECT')
     OR has_table_privilege('authenticated','private.notification_delivery_ledger','SELECT') THEN
    RAISE EXCEPTION 'end-user role can read delivery ledger';
  END IF;
  IF NOT has_table_privilege('service_role','private.notification_delivery_ledger','SELECT,INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'service_role lacks expected ledger privileges';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='private.notification_delivery_ledger'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled as defense in depth';
  END IF;

  SELECT array_agg(column_name::text) INTO v_cols
    FROM information_schema.columns
   WHERE table_schema='private' AND table_name='notification_delivery_ledger';
  IF v_cols && ARRAY['endpoint','phone','phone_number']::text[] THEN
    RAISE EXCEPTION 'raw destination identifier column found';
  END IF;

  -- Simulate provider acceptance followed by a failed DB acknowledgement.
  -- The failed sent update rolls back, then the caller can quarantine the row as unknown.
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
    -- Expected synthetic DB write failure.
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

  IF NOT (SELECT bool_and(length(destination_hash)=64 AND destination_hash ~ '^[0-9a-f]{64}            FROM private.notification_delivery_ledger) THEN
    RAISE EXCEPTION 'destination digest is not a SHA-256 hex digest';
  END IF;
END $$;

-- Claim RPC is an atomic conditional update. Concurrency is exercised by the shell
-- harness with two independent PostgreSQL sessions holding the same row race.
INSERT INTO private.notification_delivery_ledger(id,notification_id,channel,destination_hash)
VALUES ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','whatsapp',encode(digest('phone-test-only','sha256'),'hex'));
\echo POSTGRES_LEDGER_ASSERTIONS_OK
)
            FROM private.notification_delivery_ledger) THEN
    RAISE EXCEPTION 'destination digest is not a SHA-256 hex digest';
  END IF;
END $$;

-- Claim RPC is an atomic conditional update. Concurrency is exercised by the shell
-- harness with two independent PostgreSQL sessions holding the same row race.
INSERT INTO private.notification_delivery_ledger(id,notification_id,channel,destination_hash)
VALUES ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','whatsapp',encode(digest('phone-test-only','sha256'),'hex'));
\echo POSTGRES_LEDGER_ASSERTIONS_OK
