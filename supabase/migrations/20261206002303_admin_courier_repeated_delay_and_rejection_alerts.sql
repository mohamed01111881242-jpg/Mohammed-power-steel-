-- Alert platform admins when recorded courier rejections, no-responses or late pickups repeat within 30 days.
create or replace function public.admin_list_courier_reliability_alerts()
returns table(user_id uuid,courier_type text,organization_id uuid,display_name text,rejected_count bigint,late_count bigint,no_response_count bigint,total_events bigint)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select e.courier_user_id,case when e.organization_id is null then 'free'::text else 'company'::text end,e.organization_id,
  coalesce(nullif(cp.display_name,''),nullif(pp.display_name,''),nullif(pr.full_name,''),u.email::text),
  count(*) filter(where e.event_type='rejected'),count(*) filter(where e.event_type='late_pickup'),
  count(*) filter(where e.event_type='no_response'),count(*)
 from public.courier_reliability_events e join auth.users u on u.id=e.courier_user_id
 left join public.delivery_courier_profiles cp on cp.courier_user_id=e.courier_user_id and cp.organization_id=e.organization_id
 left join public.platform_courier_profiles pp on pp.user_id=e.courier_user_id
 left join public.profiles pr on pr.id=e.courier_user_id
 where e.status='recorded' and e.created_at>=now()-interval '30 days'
 group by e.courier_user_id,e.organization_id,u.email,cp.display_name,pp.display_name,pr.full_name
 having count(*) filter(where e.event_type='rejected')>=2 or count(*) filter(where e.event_type='late_pickup')>=2
  or count(*) filter(where e.event_type='no_response')>=2 or count(*)>=3
 order by count(*) desc;
end;
$$;
revoke all on function public.admin_list_courier_reliability_alerts() from public,anon;
grant execute on function public.admin_list_courier_reliability_alerts() to authenticated;
notify pgrst,'reload schema';
