
drop policy if exists courier_support_tickets_self_read on public.courier_support_tickets;
create policy courier_support_tickets_self_read
on public.courier_support_tickets
for select to authenticated
using (courier_user_id = (select auth.uid()));

drop policy if exists courier_support_messages_ticket_owner_read on public.courier_support_messages;
create policy courier_support_messages_ticket_owner_read
on public.courier_support_messages
for select to authenticated
using (
  exists (
    select 1 from public.courier_support_tickets t
    where t.id = courier_support_messages.ticket_id
      and t.courier_user_id = (select auth.uid())
  )
);

revoke all on table public.courier_support_tickets from anon, authenticated;
revoke all on table public.courier_support_messages from anon, authenticated;

grant select (id, courier_user_id, courier_source, organization_id, category, subject, status, priority, created_at, updated_at)
on public.courier_support_tickets to authenticated;

grant select (ticket_id, sender_role, body, created_at)
on public.courier_support_messages to authenticated;

alter function public.list_my_courier_support_tickets()
security invoker;
alter function public.list_my_courier_support_tickets()
set search_path = '';
