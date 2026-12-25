do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='qafla' and tablename='messages') then
    alter publication supabase_realtime add table qafla.messages;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='qafla' and tablename='conversations') then
    alter publication supabase_realtime add table qafla.conversations;
  end if;
end $$;