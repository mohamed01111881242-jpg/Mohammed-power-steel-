
create or replace function public.maaref_temp_courier_is_requester(p_user_id uuid,p_org_id uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
 select p_user_id is not null and p_org_id is not null and exists(
  select 1 from public.memberships m
  where m.organization_id=p_org_id and m.user_id=p_user_id and m.member_role in ('owner','admin','manager')
 )
$$;
revoke all on function public.maaref_temp_courier_is_requester(uuid,uuid) from public,anon,authenticated;
