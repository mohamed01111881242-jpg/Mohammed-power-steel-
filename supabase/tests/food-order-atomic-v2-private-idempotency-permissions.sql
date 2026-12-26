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
