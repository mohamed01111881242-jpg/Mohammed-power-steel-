-- Security regression for the private checkout idempotency ledger.
do $test$
begin
  if has_table_privilege('anon','private.food_order_mutation_requests','select')
     or has_table_privilege('anon','private.food_order_mutation_requests','insert')
     or has_table_privilege('anon','private.food_order_mutation_requests','update')
     or has_table_privilege('anon','private.food_order_mutation_requests','delete') then
    raise exception 'anon must not access the private checkout idempotency ledger';
  end if;

  if has_table_privilege('authenticated','private.food_order_mutation_requests','select')
     or has_table_privilege('authenticated','private.food_order_mutation_requests','insert')
     or has_table_privilege('authenticated','private.food_order_mutation_requests','update')
     or has_table_privilege('authenticated','private.food_order_mutation_requests','delete') then
    raise exception 'authenticated must not access the private checkout idempotency ledger';
  end if;

  if not has_table_privilege('postgres','private.food_order_mutation_requests','select')
     or not has_table_privilege('postgres','private.food_order_mutation_requests','insert')
     or not has_table_privilege('postgres','private.food_order_mutation_requests','update') then
    raise exception 'function owner must retain required access to the private checkout idempotency ledger';
  end if;

  if not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname='create_food_order_atomic_v2'
      and p.prosecdef
      and p.proconfig @> array['search_path=""']
  ) then
    raise exception 'atomic checkout RPC must remain SECURITY DEFINER with an empty search_path';
  end if;

  if has_function_privilege('anon',
      'public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text)',
      'EXECUTE') then
    raise exception 'anon must not execute atomic checkout';
  end if;
  if not has_function_privilege('authenticated',
      'public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text)',
      'EXECUTE') then
    raise exception 'authenticated customers must be able to execute atomic checkout';
  end if;

  if has_table_privilege('anon','public.delivery_handoff_details','select')
     or has_table_privilege('anon','public.delivery_handoff_details','insert')
     or has_table_privilege('authenticated','public.delivery_handoff_details','select')
     or has_table_privilege('authenticated','public.delivery_handoff_details','insert') then
    raise exception 'delivery contact and address handoff must remain unavailable through direct client table access';
  end if;

  if has_function_privilege('anon',
      'private.restaurant_tenant_checkout_is_entitled(uuid)','EXECUTE')
     or has_function_privilege('authenticated',
      'private.restaurant_tenant_checkout_is_entitled(uuid)','EXECUTE') then
    raise exception 'commercial entitlement helper must not be directly executable by clients';
  end if;

  if not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private'
      and p.proname='create_delivery_request_for_food_order'
      and p.prosrc ilike '%return new;%'
      and p.prosrc not ilike '%insert into public.service_requests%'
  ) then
    raise exception 'disposable replay must match hosted no-op food-order delivery trigger';
  end if;
end;
$test$;

select 'PASS: private idempotency ledger is inaccessible to anon/authenticated and checkout RPC is hardened.' as result;
