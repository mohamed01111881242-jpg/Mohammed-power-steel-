-- Ensure the restaurant partner SLA worker is registered exactly once.
-- pg_cron uses minute-based cron expressions; a one-minute cadence is sufficient
-- for a three-minute response window and works on the supported Supabase pg_cron.
DO $schedule$
DECLARE
  v_job_id bigint;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN
    RAISE EXCEPTION 'pg_cron is required for restaurant partner SLA scheduling';
  END IF;

  SELECT jobid INTO v_job_id
  FROM cron.job
  WHERE jobname='maaref-restaurant-partner-three-minute-sla';

  IF v_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(v_job_id);
  END IF;

  PERFORM cron.schedule(
    'maaref-restaurant-partner-three-minute-sla',
    '* * * * *',
    'select private.refresh_restaurant_delivery_partner_sla(null);'
  );
END
$schedule$;
