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
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
REVOKE ALL ON TABLE private.notification_delivery_ledger FROM PUBLIC, anon, authenticated;
-- Match the hosted project's existing private-schema USAGE grant: table privileges still deny data access.
GRANT USAGE ON SCHEMA private TO authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE private.notification_delivery_ledger TO service_role;

CREATE FUNCTION private.claim_notification_delivery(p_id uuid,p_max_attempts integer DEFAULT 5)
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
     AND attempts < p_max_attempts
     AND next_attempt_at <= clock_timestamp()
  RETURNING id INTO claimed_id;
  RETURN claimed_id;
END;
$$;
REVOKE ALL ON FUNCTION private.claim_notification_delivery(uuid,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.claim_notification_delivery(uuid,integer) TO service_role;

CREATE FUNCTION private.mark_notification_delivery_sent(p_id uuid, p_provider_message_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status='sent', sent_at=clock_timestamp(),
         provider_message_id=p_provider_message_id, lease_until=NULL,
         last_error=NULL, updated_at=clock_timestamp()
   WHERE id=p_id AND status='sending';
  RETURN FOUND;
END;
$$;

CREATE FUNCTION private.mark_notification_delivery_unknown(p_id uuid, p_reason text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status='unknown', lease_until=NULL,
         last_error=left(p_reason,700), updated_at=clock_timestamp()
   WHERE id=p_id AND status='sending';
  RETURN FOUND;
END;
$$;

CREATE FUNCTION private.test_fail_sent_ack()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.status='sent' AND current_setting('maaref.test_fail_sent_ack',true)='on' THEN
    RAISE EXCEPTION 'synthetic acknowledgement persistence failure';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER test_fail_sent_ack
BEFORE UPDATE OF status ON private.notification_delivery_ledger
FOR EACH ROW EXECUTE FUNCTION private.test_fail_sent_ack();

REVOKE ALL ON FUNCTION private.mark_notification_delivery_sent(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.mark_notification_delivery_unknown(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.mark_notification_delivery_sent(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION private.mark_notification_delivery_unknown(uuid,text) TO service_role;

INSERT INTO private.notification_delivery_ledger(notification_id,channel,destination_hash)
VALUES
 ('00000000-0000-4000-8000-000000000001','push',encode(digest('device-a','sha256'),'hex')),
 ('00000000-0000-4000-8000-000000000001','push',encode(digest('device-b','sha256'),'hex'));


-- Public-schema RPC façade used by the Edge Function's service-role client.
-- These functions are SECURITY INVOKER and executable only by service_role.
CREATE FUNCTION public.maaref_notification_delivery_enqueue(
  p_notification_id uuid,
  p_channel text,
  p_destinations jsonb
)
RETURNS TABLE(id uuid, destination_hash text, status text, attempts integer)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
  IF p_channel NOT IN ('push','whatsapp') THEN
    RAISE EXCEPTION 'unsupported notification channel';
  END IF;
  IF jsonb_typeof(p_destinations) <> 'array' THEN
    RAISE EXCEPTION 'destinations must be a JSON array';
  END IF;
  INSERT INTO private.notification_delivery_ledger(notification_id,channel,destination_hash)
  SELECT p_notification_id,p_channel,item->>'destination_hash'
    FROM jsonb_array_elements(p_destinations) AS item
   WHERE (item->>'destination_hash') ~ '^[0-9a-f]{64}$'
  ON CONFLICT DO NOTHING;

  RETURN QUERY
  SELECT ledger.id,ledger.destination_hash,ledger.status,ledger.attempts
    FROM private.notification_delivery_ledger AS ledger
   WHERE ledger.notification_id=p_notification_id
     AND ledger.channel=p_channel
     AND ledger.destination_hash IN (
       SELECT item->>'destination_hash' FROM jsonb_array_elements(p_destinations) AS item
     );
END;
$$;

CREATE FUNCTION public.maaref_notification_delivery_claim(p_delivery_id uuid,p_max_attempts integer DEFAULT 5)
RETURNS boolean
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT CASE WHEN p_max_attempts < 1 THEN false
              ELSE private.claim_notification_delivery(p_delivery_id,p_max_attempts) IS NOT NULL END;
$$;

CREATE FUNCTION public.maaref_notification_delivery_mark_sent(p_delivery_id uuid,p_provider_message_id text DEFAULT NULL)
RETURNS boolean
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.mark_notification_delivery_sent(p_delivery_id,p_provider_message_id);
$$;

CREATE FUNCTION public.maaref_notification_delivery_mark_failed(
  p_delivery_id uuid,p_error text,p_retryable boolean,p_max_attempts integer DEFAULT 5
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
  UPDATE private.notification_delivery_ledger
     SET status = CASE WHEN p_retryable AND attempts < p_max_attempts THEN 'pending' ELSE 'failed' END,
         next_attempt_at = CASE
           WHEN p_retryable AND attempts < p_max_attempts
           THEN clock_timestamp() + make_interval(mins => least(60, power(2, attempts)::integer))
           ELSE next_attempt_at
         END,
         lease_until = NULL,
         last_error = left(p_error,700),
         updated_at = clock_timestamp()
   WHERE id=p_delivery_id AND status='sending';
  RETURN FOUND;
END;
$$;

CREATE FUNCTION public.maaref_notification_delivery_mark_unknown(p_delivery_id uuid,p_reason text)
RETURNS boolean
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.mark_notification_delivery_unknown(p_delivery_id,p_reason);
$$;

REVOKE ALL ON FUNCTION public.maaref_notification_delivery_enqueue(uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.maaref_notification_delivery_claim(uuid,integer) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.maaref_notification_delivery_mark_sent(uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.maaref_notification_delivery_mark_failed(uuid,text,boolean,integer) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.maaref_notification_delivery_mark_unknown(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_enqueue(uuid,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_claim(uuid,integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_mark_sent(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_mark_failed(uuid,text,boolean,integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_mark_unknown(uuid,text) TO service_role;


CREATE FUNCTION public.maaref_notification_delivery_reconcile_expired(p_limit integer DEFAULT 100)
RETURNS integer
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE changed_count integer;
BEGIN
  WITH expired AS (
    SELECT id
      FROM private.notification_delivery_ledger
     WHERE status='sending' AND lease_until <= clock_timestamp()
     ORDER BY lease_until
     FOR UPDATE SKIP LOCKED
     LIMIT greatest(1,least(500,p_limit))
  )
  UPDATE private.notification_delivery_ledger AS ledger
     SET status='unknown',lease_until=NULL,
         last_error='Expired sending lease; provider outcome requires reconciliation',
         updated_at=clock_timestamp()
    FROM expired
   WHERE ledger.id=expired.id;
  GET DIAGNOSTICS changed_count = ROW_COUNT;
  RETURN changed_count;
END;
$$;

REVOKE ALL ON FUNCTION public.maaref_notification_delivery_reconcile_expired(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.maaref_notification_delivery_reconcile_expired(integer) TO service_role;
