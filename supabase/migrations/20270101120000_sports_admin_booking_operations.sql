-- Platform-admin read-only operational view of all sports bookings.
-- This does not change booking state, payments, or customer/owner access.
create or replace function public.sports_admin_list_bookings()
returns table(
 id uuid,
 facility_name text,
 court_name text,
 city text,
 customer_user_id uuid,
 owner_user_id uuid,
 starts_at timestamptz,
 ends_at timestamptz,
 amount numeric,
 currency text,
 status text,
 created_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if auth.uid() is null
   or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select b.id,f.name,c.name,f.city,b.customer_user_id,f.owner_user_id,
        b.starts_at,b.ends_at,b.amount,b.currency,b.status,b.created_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 order by b.created_at desc,b.id
 limit 200;
end;
$$;
revoke all on function public.sports_admin_list_bookings() from public,anon,authenticated;
grant execute on function public.sports_admin_list_bookings() to authenticated;
