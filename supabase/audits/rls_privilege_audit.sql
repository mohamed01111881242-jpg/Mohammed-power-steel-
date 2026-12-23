-- Read-only security inventory for an isolated/local Supabase database.
-- Run only against the local test database. This file performs SELECTs only.
-- It does not alter RLS, grants, policies, functions, or production data.

-- 1) Tables in exposed schemas and whether RLS is enabled/forced.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('r','p')
  and n.nspname in ('public','commercial')
order by n.nspname, c.relname;

-- 2) Policies: role targets, commands, USING and WITH CHECK predicates.
select
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual as using_expression,
  with_check
from pg_policies
where schemaname in ('public','commercial')
order by schemaname, tablename, policyname;

-- 3) SECURITY DEFINER functions in exposed schemas, with execute grants.
-- Any result in public/commercial requires manual review; PUBLIC execute is a red flag.
select
  n.nspname as schema_name,
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as identity_arguments,
  p.prosecdef as security_definer,
  p.proconfig as function_settings,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_can_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_can_execute,
  has_function_privilege('service_role', p.oid, 'EXECUTE') as service_role_can_execute,
  coalesce(array_to_string(p.proacl, ', '), '(default ACL)') as explicit_acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','commercial')
order by n.nspname, p.proname;

-- 4) Views in exposed schemas. Review reloptions for security_invoker=true.
select
  n.nspname as schema_name,
  c.relname as view_name,
  c.reloptions
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('v','m')
  and n.nspname in ('public','commercial')
order by n.nspname, c.relname;

-- 5) Schema/table privileges for browser-facing roles.
select
  n.nspname as schema_name,
  has_schema_privilege('anon', n.oid, 'USAGE') as anon_schema_usage,
  has_schema_privilege('authenticated', n.oid, 'USAGE') as authenticated_schema_usage
from pg_namespace n
where n.nspname in ('public','commercial')
order by n.nspname;

select
  table_schema,
  table_name,
  grantee,
  privilege_type
from information_schema.role_table_grants
where table_schema in ('public','commercial')
  and grantee in ('anon','authenticated','PUBLIC')
order by table_schema, table_name, grantee, privilege_type;

-- 6) Sequences and their browser-facing grants.
select
  sequence_schema,
  sequence_name,
  grantee,
  privilege_type
from information_schema.role_usage_grants
where object_type = 'SEQUENCE'
  and sequence_schema in ('public','commercial')
  and grantee in ('anon','authenticated','PUBLIC')
order by sequence_schema, sequence_name, grantee, privilege_type;
