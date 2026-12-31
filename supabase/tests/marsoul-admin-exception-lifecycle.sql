-- Disposable PostgreSQL contract test for durable Marsoul exception follow-up.
-- Runs after the complete migration replay. All inserted rows are rolled back.
begin;

do $test$
declare
  v_table oid := to_regclass('public.marsoul_admin_exceptions');
  v_fn oid;
  v_constraint text;
begin
  if v_table is null then raise exception 'marsoul_admin_exceptions table is missing'; end if;
  if not (select relrowsecurity from pg_class where oid=v_table) then
    raise exception 'Exception table must have RLS enabled';
  end if;
  if has_table_privilege('anon',v_table,'select') or has_table_privilege('anon',v_table,'insert')
     or has_table_privilege('anon',v_table,'update') or has_table_privilege('anon',v_table,'delete')
     or has_table_privilege('authenticated',v_table,'select') or has_table_privilege('authenticated',v_table,'insert')
     or has_table_privilege('authenticated',v_table,'update') or has_table_privilege('authenticated',v_table,'delete') then
    raise exception 'Exception table must not be directly accessible to API roles';
  end if;

  foreach v_fn in array array[
    to_regprocedure('public.marsoul_admin_sync_exceptions(jsonb)'),
    to_regprocedure('public.marsoul_admin_transition_exception(uuid,text,text)'),
    to_regprocedure('public.marsoul_admin_list_exceptions()')
  ] loop
    if v_fn is null then raise exception 'An exception lifecycle RPC is missing'; end if;
    if not (select prosecdef from pg_proc where oid=v_fn) then
      raise exception 'Exception RPC must be SECURITY DEFINER: %',v_fn::regprocedure;
    end if;
    if has_function_privilege('anon',v_fn,'EXECUTE') then
      raise exception 'Anonymous execution is forbidden: %',v_fn::regprocedure;
    end if;
    if not has_function_privilege('authenticated',v_fn,'EXECUTE') then
      raise exception 'Authenticated role must be able to call guarded RPC: %',v_fn::regprocedure;
    end if;
  end loop;

  select pg_get_constraintdef(oid) into v_constraint
  from pg_constraint
  where conrelid='public.marsoul_admin_audit_log'::regclass
    and conname='marsoul_admin_audit_log_entity_type_check';
  if v_constraint is null or position('exception' in v_constraint)=0 then
    raise exception 'Admin audit constraint must accept exception transitions';
  end if;

  begin
    perform * from public.marsoul_admin_list_exceptions();
    raise exception 'Unauthenticated exception listing unexpectedly succeeded';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform * from public.marsoul_admin_sync_exceptions('[]'::jsonb);
    raise exception 'Unauthenticated exception synchronization unexpectedly succeeded';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform public.marsoul_admin_transition_exception(gen_random_uuid(),'resolve','unauthenticated test');
    raise exception 'Unauthenticated exception transition unexpectedly succeeded';
  exception when insufficient_privilege then
    null;
  end;
end;
$test$;

insert into public.marsoul_admin_exceptions(
  exception_key,source_type,source_id,reason_code,title,details
) values(
  'ci:exception-lifecycle:unique-test','job',
  '00000000-0000-4000-8000-000000000114','ci_contract',
  'اختبار دورة الاستثناء','صف تجريبي داخل معاملة يتم التراجع عنها'
);

do $test$
begin
  begin
    insert into public.marsoul_admin_exceptions(
      exception_key,source_type,source_id,reason_code,title
    ) values(
      'ci:exception-lifecycle:unique-test','job',
      '00000000-0000-4000-8000-000000000114','ci_contract','تكرار تجريبي'
    );
    raise exception 'Stable exception identity did not prevent duplicate rows';
  exception when unique_violation then
    null;
  end;
  if (select count(*) from public.marsoul_admin_exceptions
      where exception_key='ci:exception-lifecycle:unique-test')<>1 then
    raise exception 'Exception identity uniqueness contract failed';
  end if;
end;
$test$;

insert into public.marsoul_admin_audit_log(
  entity_type,entity_id,actor_user_id,action,before_state,after_state
)
select 'exception',id,null,'CI exception audit contract',
  '{"status":"open"}'::jsonb,'{"status":"resolved"}'::jsonb
from public.marsoul_admin_exceptions
where exception_key='ci:exception-lifecycle:unique-test';

do $test$
begin
  if not exists(
    select 1 from public.marsoul_admin_audit_log
    where entity_type='exception' and action='CI exception audit contract'
      and before_state->>'status'='open' and after_state->>'status'='resolved'
  ) then raise exception 'Exception audit rows must persist before/after states'; end if;
end;
$test$;

rollback;
