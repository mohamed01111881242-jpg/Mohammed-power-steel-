
create or replace function public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
returns boolean language sql stable security definer set search_path=''
as $fn$
 with local_now as (select now() at time zone 'Africa/Cairo' as ts)
 select exists(
  select 1 from public.platform_courier_profiles p
  join public.platform_courier_operating_hours h on h.user_id=p.user_id,local_now n
  where p.user_id=p_courier_user_id and p.approval_status='approved' and not h.is_off and (
   (h.weekday=extract(dow from n.ts)::smallint and (
    (h.opens_at<=h.closes_at and n.ts::time>=h.opens_at and n.ts::time<h.closes_at)
    or (h.opens_at>h.closes_at and n.ts::time>=h.opens_at)
   ))
   or (h.weekday=((extract(dow from n.ts)::integer+6)%7)::smallint and h.opens_at>h.closes_at and n.ts::time<h.closes_at)
  )
 ) and not exists(select 1 from public.platform_courier_leave_requests l
  where l.courier_user_id=p_courier_user_id and l.status='approved' and l.starts_at<=now() and l.ends_at>now());
$fn$;
revoke all on function public.is_platform_courier_scheduled_now(uuid) from public,anon;
grant execute on function public.is_platform_courier_scheduled_now(uuid) to authenticated,service_role;
