
create or replace function public.admin_list_platform_delivery_assignments()
returns table(assignment_id uuid,delivery_request_id uuid,request_title text,request_city text,
 courier_user_id uuid,courier_name text,status text,offered_at timestamptz,attempt_expires_at timestamptz,
 attempt_number integer,delivery_priority text)
language plpgsql stable security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select a.id,a.delivery_request_id,r.title,r.city,a.courier_user_id,p.display_name,a.status,a.offered_at,
  d.expires_at,d.attempt_number,r.delivery_priority
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 join public.platform_courier_profiles p on p.user_id=a.courier_user_id
 left join lateral (select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id order by x.attempt_number desc limit 1) d on true
 order by a.updated_at desc limit 100;
end;
$fn$;
revoke all on function public.admin_list_platform_delivery_assignments() from public,anon;
grant execute on function public.admin_list_platform_delivery_assignments() to authenticated;
