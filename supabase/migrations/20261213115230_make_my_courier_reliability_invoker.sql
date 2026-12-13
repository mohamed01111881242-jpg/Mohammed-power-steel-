-- Courier reliability events are visible only to their owner.
-- The self-service RPC runs as invoker and omits reviewer identity metadata.
drop policy if exists courier_reliability_events_select_own_courier on public.courier_reliability_events;
create policy courier_reliability_events_select_own_courier
on public.courier_reliability_events
for select to authenticated
using (courier_user_id = (select auth.uid()));

grant select (id, organization_id, courier_user_id, delivery_request_id, attempt_id, event_type, impact, reason, status, created_at)
on public.courier_reliability_events to authenticated;

alter function public.get_my_courier_reliability(uuid) security invoker;
alter function public.get_my_courier_reliability(uuid) set search_path = '';
revoke all on function public.get_my_courier_reliability(uuid) from public, anon;
grant execute on function public.get_my_courier_reliability(uuid) to authenticated;
