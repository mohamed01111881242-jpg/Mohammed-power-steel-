
create or replace function public.support_get_case_context(p_case_id uuid)
returns table(related_entity_type text,related_entity_id uuid,related_label text,related_status text)
language plpgsql stable security definer set search_path=''
as $$
declare v_case public.support_cases%rowtype;v_manager boolean;
begin
 select * into v_case from public.support_cases where id=p_case_id;
 if not found then raise exception 'Support case not found';end if;
 v_manager:=public.admin_check_platform_permission('support.manage');
 if auth.uid() is null or (auth.uid() is distinct from v_case.requester_user_id and auth.uid() is distinct from v_case.assigned_to and not v_manager) then
  raise exception 'Not authorized to view this support case' using errcode='42501';
 end if;
 if v_case.related_entity_type='service_request' then
  return query select 'service_request'::text,sr.id,coalesce(sr.title,'طلب خدمة'),sr.status::text
   from public.service_requests sr where sr.id=v_case.related_entity_id;
 elsif v_case.related_entity_type='bus_booking' then
  return query select 'bus_booking'::text,b.id,
   concat('حجز باص: ',coalesce(b.pickup_label,'ركوب'),' ← ',coalesce(b.dropoff_label,'الوجهة')),b.status::text
   from public.bus_bookings b where b.id=v_case.related_entity_id;
 else
  return query select null::text,null::uuid,null::text,null::text;
 end if;
end $$;
revoke all on function public.support_get_case_context(uuid) from public,anon;
grant execute on function public.support_get_case_context(uuid) to authenticated;
