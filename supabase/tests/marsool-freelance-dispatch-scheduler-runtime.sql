\\set ON_ERROR_STOP on
begin;
do $runtime$
declare
  v_result jsonb;
  v_job record;
begin
  if session_user <> 'postgres' then
    raise exception 'Runtime scheduler test must connect as PostgreSQL';
  end if;
  select jobname,schedule,command,active into v_job
  from cron.job
  where jobname='marsool-freelance-dispatch-every-minute'
  limit 1;
  if not found or not v_job.active
     or v_job.schedule <> '* * * * *'
     or position('marsool_run_freelance_dispatch_scheduler' in v_job.command)=0 then
    raise exception 'Freelance dispatch cron job is missing, inactive or incorrectly scheduled';
  end if;
  v_result := public.marsool_run_freelance_dispatch_scheduler();
  if jsonb_typeof(v_result) <> 'object'
     or not (v_result ? 'processed')
     or not (v_result ? 'offers_created')
     or not (v_result ? 'errors')
     or (v_result->>'processed')::integer > 25
     or (v_result->>'errors')::integer > (v_result->>'processed')::integer then
    raise exception 'Scheduler returned an invalid bounded execution result: %',v_result;
  end if;
end
$runtime$;
rollback;
