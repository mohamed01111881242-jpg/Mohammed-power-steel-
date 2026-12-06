-- Remove direct table mutation privileges from browser roles.
-- Bus writes are performed through authenticated RPCs that enforce ownership
-- and scoped transport permissions. RLS does not protect TRUNCATE, so this
-- explicitly removes it (and other unnecessary table privileges) as defense
-- in depth across every public bus_* table.

do $$
declare
  r record;
begin
  for r in
    select tablename
    from pg_tables
    where schemaname = 'public'
      and tablename like 'bus\_%' escape '\\'
  loop
    execute format('revoke all privileges on table public.%I from anon', r.tablename);
    execute format(
      'revoke insert, update, delete, truncate, references, trigger on table public.%I from authenticated',
      r.tablename
    );
  end loop;
end
$$;
