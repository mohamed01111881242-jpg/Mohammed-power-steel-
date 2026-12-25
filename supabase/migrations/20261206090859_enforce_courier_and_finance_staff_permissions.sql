
do $migration$
declare r record; v_def text; v_old text; v_new text;
begin
 for r in
  select * from (values
   ('public.admin_get_courier_control_detail(uuid,text,uuid)','couriers.read'),
   ('public.admin_get_courier_performance_score(uuid,text,uuid)','couriers.read'),
   ('public.admin_list_courier_reliability_alerts()','couriers.read'),
   ('public.admin_list_courier_shift_requests(text)','couriers.read'),
   ('public.admin_list_courier_start_assignments()','couriers.read'),
   ('public.admin_list_platform_couriers()','couriers.read'),
   ('public.admin_list_platform_courier_payouts()','finance.read'),
   ('public.admin_review_platform_courier(uuid,text,text)','couriers.manage'),
   ('public.admin_review_platform_courier_leave(uuid,text,text)','couriers.manage'),
   ('public.admin_review_platform_courier_payout(uuid,text,text)','finance.manage'),
   ('public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text)','finance.manage'),
   ('public.admin_set_company_courier_status(uuid,uuid,text,text)','couriers.manage')
  ) as x(signature,permission_key)
 loop
  v_def:=pg_get_functiondef(to_regprocedure(r.signature));
  if v_def is null then raise exception 'Function not found: %',r.signature; end if;
  v_old:='not private.is_platform_admin()';
  v_new:=format('not public.admin_check_platform_permission(%L)',r.permission_key);
  if position(v_old in v_def)=0 then
   v_old:='not private.is_platform_admin()';
   if position(v_old in v_def)=0 then
    raise exception 'Expected platform-admin guard missing in %',r.signature;
   end if;
  end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
 end loop;
end
$migration$;
