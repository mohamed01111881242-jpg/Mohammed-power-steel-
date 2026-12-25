-- Allow a courier to attach only deliveries assigned to their own account to support tickets.
do $$
declare v_def text;
begin
 select pg_get_functiondef('public.create_support_case(text,text,text,text,text,uuid,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,
 'and (sr.created_by=auth.uid() or exists(select 1 from public.memberships m where m.organization_id=sr.organization_id and m.user_id=auth.uid()))',
 'and (sr.created_by=auth.uid() or exists(select 1 from public.memberships m where m.organization_id=sr.organization_id and m.user_id=auth.uid()) or exists(select 1 from public.delivery_courier_assignments d where d.delivery_request_id=sr.id and d.courier_user_id=auth.uid()) or exists(select 1 from public.platform_delivery_assignments d where d.delivery_request_id=sr.id and d.courier_user_id=auth.uid()))');
 if position('platform_delivery_assignments' in v_def)=0 then raise exception 'Could not extend courier order ownership check';end if;
 execute v_def;
end $$;
