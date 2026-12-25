create or replace function public.city_admin_list_providers()
returns table(id uuid,name text,account_type text,city text,phone text,whatsapp_phone text)
language plpgsql security definer set search_path='' as $$
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 return query select o.id,o.name,o.account_type,o.city,o.phone,o.whatsapp_phone from public.organizations o
 where o.is_listed=true order by case when o.city ilike '%العبور%' then 0 else 1 end,o.name;
end; $$;
revoke all on function public.city_admin_list_providers() from public,anon;
grant execute on function public.city_admin_list_providers() to authenticated;