\set ON_ERROR_STOP on
begin;
do $test$
declare v_def text;
begin
 if to_regprocedure('public.marsool_run_freelance_dispatch_scheduler()') is null then
   raise exception 'Marsool automatic dispatch scheduler is missing';
 end if;
 if has_function_privilege('anon','public.marsool_run_freelance_dispatch_scheduler()','EXECUTE')
    or has_function_privilege('authenticated','public.marsool_run_freelance_dispatch_scheduler()','EXECUTE')
    or has_function_privilege('service_role','public.marsool_run_freelance_dispatch_scheduler()','EXECUTE') then
   raise exception 'Scheduler must not be callable by client or service roles';
 end if;
 select pg_get_functiondef('public.marsool_run_freelance_dispatch_scheduler()'::regprocedure) into v_def;
 if position('session_user' in v_def)=0 or position('next_dispatch_at' in v_def)=0
    or position('marsool_support_dispatch_freelance_round' in v_def)=0
    or position('limit 25' in lower(v_def))=0
    or position('dispatch_exhausted' in v_def)=0 then
   raise exception 'Scheduler must be cron-only and process due rounds in bounded batches';
 end if;
 if not exists(select 1 from cron.job where jobname='marsool-freelance-dispatch-every-minute'
   and command like '%marsool_run_freelance_dispatch_scheduler%') then
   raise exception 'Marsool minute scheduler cron job is not installed';
 end if;
 if not exists(select 1 from information_schema.columns
   where table_schema='public' and table_name='marsool_delivery_requests'
     and column_name='dispatch_exhausted' and is_nullable='NO') then
   raise exception 'Dispatch exhaustion guard column is missing or nullable';
 end if;
end
$test$;
rollback;
