-- Move courier shift request listing implementation to the private schema.
create or replace function private.admin_list_courier_shift_requests(p_status text default null::text)
returns table(request_id uuid, requester_email text, counterpart_email text, courier_source text, organization_name text, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, note text, status text, review_note text, created_at timestamp with time zone)
language plpgsql stable security definer set search_path to ''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select s.id,u.email::text,cu.email::text,s.courier_source,o.name,s.request_type,s.starts_at,s.ends_at,s.note,s.status,s.review_note,s.created_at
 from public.courier_shift_requests s join auth.users u on u.id=s.requester_user_id
 left join auth.users cu on cu.id=s.counterpart_user_id left join public.organizations o on o.id=s.organization_id
 where p_status is null or s.status=p_status order by s.created_at desc limit 200;
end;
$function$;
revoke all on function private.admin_list_courier_shift_requests(text) from public,anon;
grant execute on function private.admin_list_courier_shift_requests(text) to authenticated;
create or replace function public.admin_list_courier_shift_requests(p_status text default null::text)
returns table(request_id uuid, requester_email text, counterpart_email text, courier_source text, organization_name text, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, note text, status text, review_note text, created_at timestamp with time zone)
language sql stable security invoker set search_path to ''
as $function$ select * from private.admin_list_courier_shift_requests(p_status); $function$;
revoke all on function public.admin_list_courier_shift_requests(text) from public,anon;
grant execute on function public.admin_list_courier_shift_requests(text) to authenticated;
