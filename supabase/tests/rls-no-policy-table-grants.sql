-- Disposable local PostgreSQL only.
-- Guard against API roles receiving direct access to RLS-enabled tables with no policies.
\\set ON_ERROR_STOP on
DO $guard$
DECLARE
  v_item record;
BEGIN
  IF has_schema_privilege('anon', 'private', 'USAGE') THEN
    RAISE EXCEPTION 'anon must not have USAGE on private schema';
  END IF;
  IF has_schema_privilege('authenticated', 'private', 'USAGE') THEN
    RAISE EXCEPTION 'authenticated must not have USAGE on private schema';
  END IF;
  IF has_schema_privilege('anon', 'commercial', 'USAGE') THEN
    RAISE EXCEPTION 'anon must not have USAGE on commercial schema';
  END IF;
  IF has_schema_privilege('authenticated', 'commercial', 'USAGE') THEN
    RAISE EXCEPTION 'authenticated must not have USAGE on commercial schema';
  END IF;

  FOR v_item IN
    SELECT n.nspname AS schema_name, c.relname AS table_name
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE c.relkind IN ('r','p')
      AND c.relrowsecurity
      AND n.nspname NOT IN ('pg_catalog','information_schema')
      AND NOT EXISTS (
        SELECT 1 FROM pg_policies p
        WHERE p.schemaname = n.nspname AND p.tablename = c.relname
      )
  LOOP
    IF has_table_privilege('anon', format('%I.%I', v_item.schema_name, v_item.table_name), 'SELECT')
       OR has_table_privilege('anon', format('%I.%I', v_item.schema_name, v_item.table_name), 'INSERT')
       OR has_table_privilege('anon', format('%I.%I', v_item.schema_name, v_item.table_name), 'UPDATE')
       OR has_table_privilege('anon', format('%I.%I', v_item.schema_name, v_item.table_name), 'DELETE') THEN
      RAISE EXCEPTION 'RLS-enabled table without policies is directly accessible to anon: %.%',
        v_item.schema_name, v_item.table_name;
    END IF;
    IF has_table_privilege('authenticated', format('%I.%I', v_item.schema_name, v_item.table_name), 'SELECT')
       OR has_table_privilege('authenticated', format('%I.%I', v_item.schema_name, v_item.table_name), 'INSERT')
       OR has_table_privilege('authenticated', format('%I.%I', v_item.schema_name, v_item.table_name), 'UPDATE')
       OR has_table_privilege('authenticated', format('%I.%I', v_item.schema_name, v_item.table_name), 'DELETE') THEN
      RAISE EXCEPTION 'RLS-enabled table without policies is directly accessible to authenticated: %.%',
        v_item.schema_name, v_item.table_name;
    END IF;
  END LOOP;
END
$guard$;
