create or replace function public.list_my_delivery_company_memberships()
returns table(organization_id uuid,organization_name text,member_role text,member_code text)
language sql stable security definer set search_path=''
as $function$
 select m.organization_id,o.name,m.member_role,m.member_code
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.user_id=(select auth.uid()) and m.member_role='staff' and o.account_type='delivery_company'
 order by o.name;
$function$;
revoke all on function public.list_my_delivery_company_memberships() from public,anon;
grant execute on function public.list_my_delivery_company_memberships() to authenticated;