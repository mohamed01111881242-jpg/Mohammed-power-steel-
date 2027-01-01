-- Keep one named notification-dispatch job. Never depend on pg_cron's
-- generated numeric job id: ids differ between hosted and disposable databases.
-- The command is inert until both required Vault secrets are valid.
do $migration$
declare
  v_job_id bigint;
  v_command text := $command$
    select case
      when exists (
        select 1 from vault.decrypted_secrets
        where name = 'maaref_project_url'
          and decrypted_secret like 'https://%'
      )
      and exists (
        select 1 from vault.decrypted_secrets
        where name = 'maaref_service_role_key'
          and length(decrypted_secret) > 100
          and decrypted_secret not like 'ضع_مفتاح%'
      )
      then net.http_post(
        url := rtrim((
          select decrypted_secret from vault.decrypted_secrets
          where name = 'maaref_project_url'
        ), '/') || '/functions/v1/maaref-notification-dispatcher',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'apikey', (
            select decrypted_secret from vault.decrypted_secrets
            where name = 'maaref_service_role_key'
          ),
          'Authorization', 'Bearer ' || (
            select decrypted_secret from vault.decrypted_secrets
            where name = 'maaref_service_role_key'
          )
        ),
        body := '{"action":"dispatch"}'::jsonb
      )
      else null
    end;
  $command$;
begin
  select jobid
    into v_job_id
  from cron.job
  where jobname = 'maaref-notification-dispatch-every-minute'
  order by jobid
  limit 1;

  if v_job_id is null then
    perform cron.schedule(
      'maaref-notification-dispatch-every-minute',
      '* * * * *',
      v_command
    );
  else
    perform cron.alter_job(
      job_id := v_job_id,
      schedule := '* * * * *',
      command := v_command,
      active := true
    );
  end if;
end
$migration$;
