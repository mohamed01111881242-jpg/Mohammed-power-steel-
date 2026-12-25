do $$
declare r record;
begin
  for r in
    select tablename
    from pg_tables
    where schemaname = 'public'
      and tablename like 'bus\_%' escape '\'
  loop
    execute format('revoke all privileges on table public.%I from anon', r.tablename);
    execute format('revoke insert, update, delete, truncate, references, trigger on table public.%I from authenticated', r.tablename);
  end loop;
end
$$;