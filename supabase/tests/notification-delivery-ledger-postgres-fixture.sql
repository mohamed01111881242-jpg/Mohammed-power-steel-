-- Disposable PostgreSQL contract fixture. Never apply to a hosted Supabase project.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA private;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;

CREATE TABLE private.notification_delivery_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  notification_id uuid NOT NULL,
  channel text NOT NULL CHECK (channel IN ('push','whatsapp')),
  destination_hash text NOT NULL CHECK (destination_hash ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','sending','sent','failed','unknown')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  lease_until timestamptz,
  sent_at timestamptz,
  provider_message_id text,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (notification_id, channel, destination_hash)
);
ALTER TABLE private.notification_delivery_ledger ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE private.notification_delivery_ledger FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE private.notification_delivery_ledger TO service_role;

CREATE FUNCTION private.claim_notification_delivery(p_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE claimed_id uuid;
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status = 'sending',
         attempts = attempts + 1,
         lease_until = clock_timestamp() + interval '5 minutes',
         updated_at = clock_timestamp()
   WHERE id = p_id
     AND status = 'pending'
     AND next_attempt_at <= clock_timestamp()
  RETURNING id INTO claimed_id;
  RETURN claimed_id;
END;
$$;
REVOKE ALL ON FUNCTION private.claim_notification_delivery(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.claim_notification_delivery(uuid) TO service_role;

CREATE FUNCTION private.mark_notification_delivery_sent(p_id uuid, p_provider_message_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status='sent', sent_at=clock_timestamp(),
         provider_message_id=p_provider_message_id, lease_until=NULL,
         last_error=NULL, updated_at=clock_timestamp()
   WHERE id=p_id AND status='sending';
  RETURN FOUND;
END;
$;

CREATE FUNCTION private.mark_notification_delivery_unknown(p_id uuid, p_reason text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status='unknown', lease_until=NULL,
         last_error=left(p_reason,700), updated_at=clock_timestamp()
   WHERE id=p_id AND status='sending';
  RETURN FOUND;
END;
$;

CREATE FUNCTION private.test_fail_sent_ack()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $
BEGIN
  IF NEW.status='sent' AND current_setting('maaref.test_fail_sent_ack',true)='on' THEN
    RAISE EXCEPTION 'synthetic acknowledgement persistence failure';
  END IF;
  RETURN NEW;
END;
$;
CREATE TRIGGER test_fail_sent_ack
BEFORE UPDATE OF status ON private.notification_delivery_ledger
FOR EACH ROW EXECUTE FUNCTION private.test_fail_sent_ack();

REVOKE ALL ON FUNCTION private.mark_notification_delivery_sent(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.mark_notification_delivery_unknown(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.mark_notification_delivery_sent(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION private.mark_notification_delivery_unknown(uuid,text) TO service_role;

-- Deterministic test rows: one notification fan-out to two distinct device hashes.
INSERT INTO private.notification_delivery_ledger(notification_id,channel,destination_hash)
VALUES
 ('00000000-0000-4000-8000-000000000001','push',encode(digest('device-a','sha256'),'hex')),
 ('00000000-0000-4000-8000-000000000001','push',encode(digest('device-b','sha256'),'hex'));
