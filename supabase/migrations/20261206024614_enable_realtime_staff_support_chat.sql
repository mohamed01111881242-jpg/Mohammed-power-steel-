
grant select on public.courier_support_messages, public.courier_support_tickets to authenticated;

drop policy if exists supervisor_support_read_messages on public.courier_support_messages;
create policy supervisor_support_read_messages
on public.courier_support_messages
for select to authenticated
using (public.admin_check_platform_permission('support.read'));

drop policy if exists supervisor_support_read_tickets on public.courier_support_tickets;
create policy supervisor_support_read_tickets
on public.courier_support_tickets
for select to authenticated
using (public.admin_check_platform_permission('support.read'));

do $$
begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') then
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='courier_support_messages') then
   execute 'alter publication supabase_realtime add table public.courier_support_messages';
  end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='courier_support_tickets') then
   execute 'alter publication supabase_realtime add table public.courier_support_tickets';
  end if;
 end if;
end $$;
