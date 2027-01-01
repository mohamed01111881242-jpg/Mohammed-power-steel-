
drop policy if exists courier_shift_requests_participant_read on public.courier_shift_requests;
create policy courier_shift_requests_participant_read
on public.courier_shift_requests
for select to authenticated
using (
  requester_user_id = (select auth.uid())
  or counterpart_user_id = (select auth.uid())
);

revoke all on table public.courier_shift_requests from anon, authenticated;
grant select (id, requester_user_id, counterpart_user_id, courier_source, organization_id, request_type, starts_at, ends_at, note, status, review_note, created_at)
on public.courier_shift_requests to authenticated;

alter function public.list_my_courier_shift_requests()
security invoker;
alter function public.list_my_courier_shift_requests()
set search_path = '';
