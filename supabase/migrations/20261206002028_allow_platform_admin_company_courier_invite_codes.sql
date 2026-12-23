-- Let platform admins issue invite codes for any delivery company; company managers can still issue codes for their own company.
create or replace function public.create_courier_registration_code(p_source text,p_organization_id uuid default null)
returns text language plpgsql security definer set search_path=''
as $$
declare v_code text;v_org uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source='platform' then
  if not private.is_platform_admin() or p_organization_id is not null then
   raise exception 'صلاحية إدارة المنصة مطلوبة لإنشاء كود مندوب حر' using errcode='42501';
  end if;
 elsif p_source='company' then
  if p_organization_id is null or (
   not private.is_platform_admin() and not private.has_org_role(p_organization_id,array['owner','admin','manager'])
  ) then raise exception 'صلاحية إدارة شركة التوصيل مطلوبة' using errcode='42501'; end if;
  select id into v_org from public.organizations where id=p_organization_id and account_type='delivery_company';
  if v_org is null then raise exception 'شركة التوصيل غير موجودة'; end if;
 else raise exception 'نوع كود التسجيل غير صالح'; end if;
 v_code:='MRF-'||upper(encode(extensions.gen_random_bytes(10),'hex'));
 insert into public.courier_registration_codes(code_hash,courier_source,organization_id,created_by,expires_at)
 values(md5(v_code),p_source,p_organization_id,auth.uid(),now()+interval '14 days');
 return v_code;
end;
$$;
revoke all on function public.create_courier_registration_code(text,uuid) from public,anon;
grant execute on function public.create_courier_registration_code(text,uuid) to authenticated;
notify pgrst,'reload schema';
