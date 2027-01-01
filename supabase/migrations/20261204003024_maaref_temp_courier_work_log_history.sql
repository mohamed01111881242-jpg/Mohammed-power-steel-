
create or replace function public.list_temp_courier_work_logs(p_booking_id uuid)
returns table(log_id uuid,entry_type text,description text,proof_url text,created_at timestamptz,logged_by_courier boolean)
language sql stable security definer set search_path=public,auth,pg_temp as $$
 select l.id,l.entry_type,l.description,l.proof_url,l.created_at,(l.actor_user_id=b.selected_courier_user_id)
 from public.maaref_temp_courier_work_logs l
 join public.maaref_temp_courier_bookings b on b.id=l.booking_id
 where l.booking_id=p_booking_id and auth.uid() is not null and (
  b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
 )
 order by l.created_at asc
$$;
revoke all on function public.list_temp_courier_work_logs(uuid) from public,anon;
grant execute on function public.list_temp_courier_work_logs(uuid) to authenticated;
