-- READ-ONLY schema inventory for Maaref platform courier recovery.
-- Run in Supabase SQL Editor only after selecting the intended project.
-- This query reads PostgreSQL catalogs; it does not read application rows or mutate schema/data.
-- Export the result as JSON/CSV and review for secrets before sharing.

with target_tables(schema_name, table_name) as (
  values
    ('public','platform_courier_profiles'),
    ('public','platform_courier_presence'),
    ('public','platform_courier_response_metrics'),
    ('public','platform_courier_operating_hours'),
    ('public','platform_courier_leave_requests'),
    ('public','platform_courier_wallet_ledger'),
    ('public','platform_courier_payout_requests'),
    ('public','platform_delivery_assignments'),
    ('public','platform_delivery_dispatch_attempts'),
    ('public','platform_delivery_events'),
    ('public','courier_monitoring_events'),
    ('public','delivery_handoff_proofs'),
    ('public','courier_zone_groups'),
    ('public','courier_zone_group_members'),
    ('public','courier_operating_zones'),
    ('public','courier_operating_hours'),
    ('public','courier_start_assignments'),
    ('public','courier_start_attendance'),
    ('public','courier_start_reminder_log'),
    ('public','admin_courier_location_history'),
    ('public','platform_admin_audit_log'),
    ('public','courier_support_tickets'),
    ('public','courier_support_messages')
),
resolved as (
  select t.schema_name,t.table_name,c.oid,c.relrowsecurity,c.relforcerowsecurity
  from target_tables t
  left join pg_namespace n on n.nspname=t.schema_name
  left join pg_class c on c.relnamespace=n.oid and c.relname=t.table_name and c.relkind in ('r','p')
),
table_report as (
  select r.schema_name,r.table_name,
    case when r.oid is null then 'MISSING' else 'FOUND' end as relation_status,
    r.relrowsecurity as rls_enabled,
    r.relforcerowsecurity as rls_forced,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'ordinal_position',a.attnum,'column',a.attname,
        'type',format_type(a.atttypid,a.atttypmod),
        'not_null',a.attnotnull,
        'default',pg_get_expr(ad.adbin,ad.adrelid)
      ) order by a.attnum)
      from pg_attribute a
      left join pg_attrdef ad on ad.adrelid=a.attrelid and ad.adnum=a.attnum
      where a.attrelid=r.oid and a.attnum>0 and not a.attisdropped
    ),'[]'::jsonb) as columns,
    coalesce((
      select jsonb_agg(jsonb_build_object('name',con.conname,'type',con.contype,'definition',pg_get_constraintdef(con.oid,true)) order by con.conname)
      from pg_constraint con where con.conrelid=r.oid
    ),'[]'::jsonb) as constraints,
    coalesce((
      select jsonb_agg(jsonb_build_object('name',i.relname,'definition',pg_get_indexdef(ix.indexrelid)) order by i.relname)
      from pg_index ix join pg_class i on i.oid=ix.indexrelid where ix.indrelid=r.oid
    ),'[]'::jsonb) as indexes,
    coalesce((
      select jsonb_agg(jsonb_build_object('name',p.policyname,'command',p.cmd,'roles',p.roles,'using',p.qual,'with_check',p.with_check) order by p.policyname)
      from pg_policies p where p.schemaname=r.schema_name and p.tablename=r.table_name
    ),'[]'::jsonb) as policies,
    coalesce((
      select jsonb_agg(jsonb_build_object('name',g.tgname,'definition',pg_get_triggerdef(g.oid,true),'function',pn.nspname||'.'||pr.proname) order by g.tgname)
      from pg_trigger g join pg_proc pr on pr.oid=g.tgfoid join pg_namespace pn on pn.oid=pr.pronamespace
      where g.tgrelid=r.oid and not g.tgisinternal
    ),'[]'::jsonb) as triggers
  from resolved r
),
routine_report as (
  select coalesce(jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'name',p.proname,
    'identity_arguments',pg_get_function_identity_arguments(p.oid),
    'security_definer',p.prosecdef,
    'volatility',p.provolatile,
    'language',l.lanname,
    'search_path',coalesce(array_to_string(p.proconfig,','),'(default)')
  ) order by n.nspname,p.proname,pg_get_function_identity_arguments(p.oid)),'[]'::jsonb) as routines
  from pg_proc p
  join pg_namespace n on n.oid=p.pronamespace
  join pg_language l on l.oid=p.prolang
  where n.nspname in ('public','private')
    and (
      p.proname ilike '%courier%' or p.proname ilike '%delivery%'
      or p.proname ilike '%handoff%' or p.proname ilike '%attendance%'
      or p.proname ilike '%zone%' or p.proname ilike '%location%'
    )
)
select jsonb_pretty(jsonb_build_object(
  'generated_at',now(),
  'scope','catalog metadata only; no application rows',
  'tables',(select jsonb_agg(to_jsonb(t) order by t.schema_name,t.table_name) from table_report t),
  'related_routines',(select routines from routine_report)
)) as read_only_schema_inventory;
