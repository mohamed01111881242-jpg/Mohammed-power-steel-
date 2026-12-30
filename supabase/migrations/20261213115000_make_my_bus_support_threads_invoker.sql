-- Make the user's own bus support thread listing invoker-safe.
drop policy if exists bus_support_threads_owner_read on public.bus_support_threads;
create policy bus_support_threads_owner_read
on public.bus_support_threads
for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists bus_support_messages_thread_owner_read on public.bus_support_messages;
create policy bus_support_messages_thread_owner_read
on public.bus_support_messages
for select to authenticated
using (
  exists (
    select 1 from public.bus_support_threads t
    where t.id = bus_support_messages.thread_id
      and t.user_id = (select auth.uid())
  )
);

revoke all on table public.bus_support_threads from anon, authenticated;
revoke all on table public.bus_support_messages from anon, authenticated;

grant select (id, user_id, trip_id, booking_id, category, subject, status, priority, created_at, updated_at)
on public.bus_support_threads to authenticated;

grant select (thread_id, sender_role, body, created_at)
on public.bus_support_messages to authenticated;

alter function public.list_my_bus_support_threads()
security invoker;
alter function public.list_my_bus_support_threads()
set search_path = '';
