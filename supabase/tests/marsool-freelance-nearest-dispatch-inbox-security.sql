\set ON_ERROR_STOP on
begin;
do $test$
declare v_def text;
begin
  if to_regprocedure('public.marsool_support_dispatch_freelance_round(uuid,integer,text)') is null
     or to_regprocedure('public.marsool_get_my_freelance_offers()') is null then
    raise exception 'Nearest-first Marsool dispatch and courier inbox RPCs are missing';
  end if;
  if has_function_privilege('anon','public.marsool_support_dispatch_freelance_round(uuid,integer,text)','EXECUTE')
     or has_function_privilege('anon','public.marsool_get_my_freelance_offers()','EXECUTE') then
    raise exception 'Anonymous execution must be denied';
  end if;
  if not has_function_privilege('authenticated','public.marsool_support_dispatch_freelance_round(uuid,integer,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.marsool_get_my_freelance_offers()','EXECUTE') then
    raise exception 'Authenticated RPC grants are missing';
  end if;
  select pg_get_functiondef('public.marsool_support_dispatch_freelance_round(uuid,integer,text)'::regprocedure) into v_def;
  if position('support.manage' in v_def)=0
     or position('6371' in v_def)=0
     or position('dispatch_round' in v_def)=0
     or position('last_location_at' in v_def)=0
     or position('freelance' in v_def)=0
     or position('45 seconds' in v_def)=0 then
    raise exception 'Dispatch round must be nearest-first, fresh-GPS, freelance-only and short-lived';
  end if;
  if position('platform_courier' in v_def)>0 or position('delivery_courier' in v_def)>0 then
    raise exception 'Marsool dispatch must not touch direct-restaurant courier lanes';
  end if;
  select pg_get_functiondef('public.marsool_get_my_freelance_offers()'::regprocedure) into v_def;
  if position('auth.uid()' in v_def)=0
     or position('origin_snapshot' in v_def)=0
     or position('destination_snapshot' in v_def)=0
     or position('address' in lower(v_def))>0 then
    raise exception 'Courier inbox must be own-offer scoped and avoid exact address disclosure';
  end if;
  if has_table_privilege('authenticated','public.marsool_delivery_requests','SELECT')
     or has_table_privilege('authenticated','public.marsool_dispatch_assignments','SELECT') then
    raise exception 'Courier reads must remain RPC-scoped; no direct table access';
  end if;
end
$test$;
rollback;
