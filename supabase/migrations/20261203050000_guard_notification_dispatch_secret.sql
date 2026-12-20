-- Keep the notification dispatcher scheduled, but do not send requests while
-- the Vault service-role key is still a setup placeholder. The job resumes
-- automatically as soon as the owner stores a valid key.
-- Disposable database baselines may not contain this scheduled job. Only alter
-- it when it exists and is owned by the migration role; never fail replay merely
-- because a local test database has a different cron catalog.
do $$
begin
  if exists (
    select 1
    from cron.job
    where jobid = 2
      and username = current_user
  ) then
    perform cron.alter_job(
      job_id := 2,
      command := $cron$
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
              'Authorization', 'Bearer ' || (
                select decrypted_secret from vault.decrypted_secrets
                where name = 'maaref_service_role_key'
              )
            ),
            body := '{"action":"dispatch"}'::jsonb
          )
          else null
        end;
      $cron$
    );
  else
    raise notice 'Skipping notification cron job update: job 2 is absent or owned by another role in this database.';
  end if;
end;
$$;
