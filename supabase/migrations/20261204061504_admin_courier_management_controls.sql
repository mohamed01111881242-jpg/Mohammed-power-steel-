create or replace function public.admin_list_all_couriers()
returns table(
 user_id uuid,email text,display_name text,phone text,courier_type text,
 organization_id uuid,organization_name text,company_status text,approval_status text,
 is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint,created_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pr.full_name,''),u.email::text),
  coalesce(cp.phone,pr.phone), 'company'::text,
  m.organization_id,o.name,coalesce(cp.company_status,'active'),null::text,
  coalesce(dp.is_available,false),dp.current_city,dp.last_seen_at,
  (select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=m.organization_id and a.courier_user_id=m.user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  m.created_at
 from public.memberships m
 join auth.users u on u.id=m.user_id
 join public.organizations o on o.id=m.organization_id
 left join public.profiles pr on pr.id=m.user_id
 left join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 left join public.delivery_courier_presence dp on dp.organization_id=m.organization_id and dp.user_id=m.user_id
 where m.member_role='staff' and o.account_type='delivery_company'
 union all
 select p.user_id,u.email::text,p.display_name,p.phone,'free'::text,
  null::uuid,null::text,null::text,p.approval_status,
  coalesce(pp.is_available,false),pp.current_city,pp.last_seen_at,
  (select count(*) from public.platform_delivery_assignments a
   where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 join auth.users u on u.id=p.user_id
 left join public.platform_courier_presence pp on pp.user_id=p.user_id
 order by 14 desc nulls last;
end;
$$;

create or replace function public.admin_set_company_courier_status(
 p_organization_id uuid,p_courier_user_id uuid,p_status text,p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 if p_status not in ('active','suspended') then raise exception 'Invalid courier status'; end if;
 if not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
  where m.organization_id=p_organization_id and m.user_id=p_courier_user_id
   and m.member_role='staff' and o.account_type='delivery_company') then
  raise exception 'Courier is not a delivery-company member';
 end if;
 insert into public.delivery_courier_profiles(organization_id,courier_user_id,company_status)
 values(p_organization_id,p_courier_user_id,p_status)
 on conflict(organization_id,courier_user_id) do update
 set company_status=excluded.company_status,updated_at=now();
 if p_status='suspended' then
  update public.delivery_courier_presence set is_available=false,updated_at=now()
  where organization_id=p_organization_id and user_id=p_courier_user_id;
 end if;
 insert into public.delivery_courier_profile_events(organization_id,courier_user_id,actor_user_id,event_type,details)
 values(p_organization_id,p_courier_user_id,auth.uid(),
  case when p_status='suspended' then 'suspended' else 'reactivated' end,
  jsonb_build_object('source','platform_admin','reason',left(coalesce(p_reason,''),500)));
 return jsonb_build_object('success',true,'status',p_status);
end;
$$;

revoke all on function public.admin_list_all_couriers() from public,anon;
grant execute on function public.admin_list_all_couriers() to authenticated;
revoke all on function public.admin_set_company_courier_status(uuid,uuid,text,text) from public,anon;
grant execute on function public.admin_set_company_courier_status(uuid,uuid,text,text) to authenticated;