
create or replace function public.admin_list_finance_wallet_recipients()
returns table(user_id uuid,display_name text,email text)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
  raise exception 'Finance manage permission required' using errcode='42501';
 end if;
 return query
 select p.user_id,p.display_name,u.email::text
 from public.platform_courier_profiles p join auth.users u on u.id=p.user_id
 where p.approval_status='approved'
 order by p.display_name,u.email;
end;
$function$;
