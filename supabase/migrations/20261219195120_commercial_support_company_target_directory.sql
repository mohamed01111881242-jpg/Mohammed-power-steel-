-- Provide the company support portal with only the commercial entities the signed-in user may manage.
begin;
create or replace function public.commercial_support_my_targets()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select jsonb_build_object(
  'companies',coalesce((select jsonb_agg(jsonb_build_object('type','tenant','id',t.id,'name',t.display_name,'status',t.status) order by t.created_at desc)
   from commercial.business_tenants t join commercial.tenant_memberships m on m.tenant_id=t.id
   where m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin') and t.status='active'),'[]'::jsonb),
  'resellers',coalesce((select jsonb_agg(jsonb_build_object('type','reseller','id',r.id,'name',r.legal_name,'status',r.status) order by r.created_at desc)
   from commercial.resellers r where r.owner_user_id=auth.uid() and r.status='active'),'[]'::jsonb)
 ) into v_result;
 return v_result;
end $$;
revoke all on function public.commercial_support_my_targets() from public,anon,authenticated;
grant execute on function public.commercial_support_my_targets() to authenticated;
commit;
