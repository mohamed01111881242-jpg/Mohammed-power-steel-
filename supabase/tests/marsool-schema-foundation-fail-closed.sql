\set ON_ERROR_STOP on

begin;

do $test$
declare
  v_expected text[] := array[
    'marsool_company_contracts',
    'marsool_company_contract_events',
    'marsool_courier_profiles',
    'marsool_company_courier_memberships',
    'marsool_courier_groups',
    'marsool_group_members',
    'marsool_group_zones',
    'marsool_group_shifts',
    'marsool_pricing_policies',
    'marsool_delivery_requests',
    'marsool_dispatch_assignments',
    'marsool_dispatch_events',
    'marsool_presence',
    'marsool_finance_ledger',
    'marsool_partner_assistance',
    'marsool_partner_assistance_events'
  ];
  v_table text;
  v_count integer;
begin
  select count(*) into v_count
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind = 'r'
    and c.relname = any(v_expected);

  if v_count <> cardinality(v_expected) then
    raise exception 'Expected % Marsool foundation tables, found %',
      cardinality(v_expected), v_count;
  end if;

  foreach v_table in array v_expected loop
    if not exists (
      select 1
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public'
        and c.relname = v_table
        and c.relrowsecurity
    ) then
      raise exception 'RLS is not enabled on public.%', v_table;
    end if;

    if exists (
      select 1
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      join pg_policies p on p.schemaname = n.nspname and p.tablename = c.relname
      where n.nspname = 'public'
        and c.relname = v_table
    ) then
      raise exception 'Unexpected client policy on public.%; foundation must remain closed', v_table;
    end if;

    if has_table_privilege('anon', format('public.%I', v_table), 'SELECT')
       or has_table_privilege('anon', format('public.%I', v_table), 'INSERT')
       or has_table_privilege('anon', format('public.%I', v_table), 'UPDATE')
       or has_table_privilege('anon', format('public.%I', v_table), 'DELETE')
       or has_table_privilege('authenticated', format('public.%I', v_table), 'SELECT')
       or has_table_privilege('authenticated', format('public.%I', v_table), 'INSERT')
       or has_table_privilege('authenticated', format('public.%I', v_table), 'UPDATE')
       or has_table_privilege('authenticated', format('public.%I', v_table), 'DELETE') then
      raise exception 'Direct anon/authenticated table privilege exists on public.%', v_table;
    end if;
  end loop;

  -- Marsool foreign keys may point only to Marsool-owned tables, Auth users,
  -- or the existing organization identity. They must never cross into either
  -- legacy courier lane, service_requests, or shared wallet/finance ledgers.
  if exists (
    select 1
    from pg_constraint fk
    join pg_class src on src.oid = fk.conrelid
    join pg_namespace src_ns on src_ns.oid = src.relnamespace
    join pg_class dst on dst.oid = fk.confrelid
    join pg_namespace dst_ns on dst_ns.oid = dst.relnamespace
    where fk.contype = 'f'
      and src_ns.nspname = 'public'
      and src.relname = any(v_expected)
      and not (
        (dst_ns.nspname = 'public' and dst.relname = any(v_expected))
        -- Marsool-owned extensions added by later isolated migrations.
        or (dst_ns.nspname = 'public' and dst.relname in (
          'marsool_partner_assistance_events',
          'marsool_partner_assistance_offers',
          'marsool_commission_policies',
          'marsool_delivery_quote_events'
        ))
        or (dst_ns.nspname = 'public' and dst.relname = 'organizations')
        or (dst_ns.nspname = 'auth' and dst.relname = 'users')
      )
  ) then
    raise exception 'Marsool foundation contains a foreign key into a non-Marsool legacy domain';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and indexname = 'marsool_one_accepted_assignment_per_request'
  ) then
    raise exception 'Missing single-accepted-assignment unique index';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and indexname = 'marsool_one_active_partner_per_request'
  ) then
    raise exception 'Missing one-active-partner-per-request unique index';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and indexname = 'marsool_partner_assistance_events_idempotency_key_key'
  ) then
    raise exception 'Missing unique idempotency key for partner-assistance audit events';
  end if;

  if (
    select count(*)
    from pg_attribute a
    join pg_class c on c.oid = a.attrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'marsool_partner_assistance_events'
      and a.attname in ('assistance_id','request_id','actor_user_id','event_type',
                        'previous_status','resulting_status','reason',
                        'event_details','idempotency_key','created_at')
      and not a.attisdropped
  ) <> 10 then
    raise exception 'Partner-assistance audit event schema is incomplete';
  end if;
end
$test$;

rollback;
