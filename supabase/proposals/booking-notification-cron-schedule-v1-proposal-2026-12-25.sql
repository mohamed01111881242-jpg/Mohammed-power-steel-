-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Schedule the booking outbox Edge Function after:
-- 1) all booking SQL proposals have passed isolated PostgreSQL runtime tests;
-- 2) booking-notification-dispatcher has been deployed and auth-check succeeds;
-- 3) the booking schema and RPCs have been installed through an approved migration.
--
-- Read-only live reconnaissance found pg_cron 1.6.4, pg_net 0.20.4, and
-- Vault entries named maaref_project_url and maaref_service_role_key.
-- This proposal reads those secrets at execution time; it never embeds values.

do $schedule$
declare
  v_project_url text;
  v_service_key text;
begin
  if not exists (select 1 from pg_catalog.pg_extension where extname='pg_cron')
     or not exists (select 1 from pg_catalog.pg_extension where extname='pg_net') then
    raise exception 'pg_cron and pg_net must be installed before scheduling the booking worker';
  end if;

  select decrypted_secret into v_project_url
  from vault.decrypted_secrets where name='maaref_project_url';
  select decrypted_secret into v_service_key
  from vault.decrypted_secrets where name='maaref_service_role_key';

  if nullif(v_project_url,'') is null or nullif(v_service_key,'') is null then
    raise exception 'Required Maaref Vault secrets are missing';
  end if;
  if v_project_url !~ '^https://[a-z0-9-]+\.supabase\.co/?$' then
    raise exception 'Maaref project URL has an unexpected format';
  end if;

  perform cron.unschedule('maaref-booking-notification-dispatch-every-minute');

  perform cron.schedule(
    'maaref-booking-notification-dispatch-every-minute',
    '* * * * *',
    $job$
      select net.http_post(
        url := rtrim((select decrypted_secret from vault.decrypted_secrets where name='maaref_project_url'), '/')
          || '/functions/v1/booking-notification-dispatcher',
        body := jsonb_build_object('action','dispatch','limit',5),
        headers := jsonb_build_object(
          'Content-Type','application/json',
          'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name='maaref_service_role_key'),
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='maaref_service_role_key')
        ),
        timeout_milliseconds := 15000
      );
    $job$
  );
end;
$schedule$;
