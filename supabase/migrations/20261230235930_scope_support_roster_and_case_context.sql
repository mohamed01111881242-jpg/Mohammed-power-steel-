-- Close two remaining support read paths that did not re-check department scope.
-- Agent roster visibility is limited to overlapping departments; supervisors see all.
-- Related case context requires requester, authorized assigned agent, or supervisor.

create or replace function public.support_list_agents()
returns table(
  user_id uuid,
  full_name text,
  email text,
  is_supervisor boolean,
  departments text[]
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_manager boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  v_manager := private.is_platform_admin()
    or public.admin_check_platform_permission('support.manage');

  if not v_manager and not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
  end if;

  return query
  select s.user_id,coalesce(p.full_name,''),u.email::text,
         ('support.manage'=any(s.permissions)),s.support_departments
  from public.platform_admin_staff s
  join auth.users u on u.id=s.user_id
  left join public.profiles p on p.id=s.user_id
  where s.is_active
    and 'support.read'=any(s.permissions)
    and not exists (
      select 1 from public.platform_admins owner_row
      where owner_row.user_id=s.user_id
    )
    and (
      v_manager
      or exists (
        select 1
        from public.platform_admin_staff caller
        where caller.user_id=(select auth.uid())
          and caller.is_active
          and 'support.read'=any(caller.permissions)
          and (
            'all'=any(caller.support_departments)
            or 'all'=any(s.support_departments)
            or 'general'=any(caller.support_departments)
            or 'general'=any(s.support_departments)
            or caller.support_departments && s.support_departments
          )
      )
    )
  union all
  select a.user_id,coalesce(p.full_name,''),u.email::text,true,array['all']::text[]
  from public.platform_admins a
  join auth.users u on u.id=a.user_id
  left join public.profiles p on p.id=a.user_id
  where v_manager
  order by 2,3;
end;
$function$;

create or replace function public.support_get_case_context(p_case_id uuid)
returns table(
  related_entity_type text,
  related_entity_id uuid,
  related_label text,
  related_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select * into v_case
  from public.support_cases
  where id=p_case_id;
  if not found then
    raise exception 'Support case not found or access denied' using errcode='42501';
  end if;

  v_manager := private.is_platform_admin()
    or public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid()=v_case.assigned_to
    and private.is_support_agent_for_department(auth.uid(),v_case.department);

  if auth.uid() is distinct from v_case.requester_user_id
     and not v_is_assigned_agent and not v_manager then
    raise exception 'Support case not found or access denied' using errcode='42501';
  end if;

  if v_case.related_entity_type='service_request' then
    return query
      select 'service_request'::text,sr.id,coalesce(sr.title,'طلب خدمة'),sr.status::text
      from public.service_requests sr
      where sr.id=v_case.related_entity_id;
  elsif v_case.related_entity_type='bus_booking' then
    return query
      select 'bus_booking'::text,b.id,
        concat('حجز باص: ',coalesce(b.pickup_label,'ركوب'),' ← ',coalesce(b.dropoff_label,'الوجهة')),
        b.status::text
      from public.bus_bookings b
      where b.id=v_case.related_entity_id;
  else
    return query select null::text,null::uuid,null::text,null::text;
  end if;
end;
$function$;

revoke all on function public.support_list_agents() from public,anon;
revoke all on function public.support_get_case_context(uuid) from public,anon;
grant execute on function public.support_list_agents() to authenticated;
grant execute on function public.support_get_case_context(uuid) to authenticated;
