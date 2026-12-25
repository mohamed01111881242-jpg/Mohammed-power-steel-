create or replace function public.get_my_courier_start_assignment()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_assignment public.courier_start_assignments%rowtype;v_today date:=(now() at time zone 'Africa/Cairo')::date;
 v_attendance jsonb;v_shift_start time;v_zones jsonb:='[]'::jsonb;v_has_group boolean:=false;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول';end if;
 select * into v_assignment from public.courier_start_assignments where user_id=auth.uid() and is_active and v_today between active_from and active_until order by updated_at desc limit 1;
 if v_assignment.id is null then return jsonb_build_object('assigned',false);end if;
 v_shift_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,v_assignment.organization_id,v_today,v_assignment.start_time);
 select exists(select 1 from public.courier_zone_group_members m join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  where m.user_id=auth.uid() and g.courier_source=v_assignment.courier_source and g.organization_id is not distinct from v_assignment.organization_id) into v_has_group;
 select coalesce(jsonb_agg(jsonb_build_object('group_name',g.name,'zone_name',z.name,'coordinates',z.polygon_coordinates,'color',z.color)),'[]'::jsonb)
 into v_zones from public.courier_zone_group_members m join public.courier_zone_groups g on g.id=m.group_id and g.is_active
 join public.courier_operating_zones z on z.group_id=g.id and z.is_active
 where m.user_id=auth.uid() and g.courier_source=v_assignment.courier_source and g.organization_id is not distinct from v_assignment.organization_id;
 select jsonb_build_object('checked_in',true,'checked_in_at',a.checked_in_at,'distance_m',a.distance_m,'status',a.status)
 into v_attendance from public.courier_start_attendance a where a.assignment_id=v_assignment.id and a.work_date=v_today;
 return jsonb_build_object('assigned',true,'assignment',jsonb_build_object('id',v_assignment.id,'source',v_assignment.courier_source,'organization_id',v_assignment.organization_id,
  'place_label',v_assignment.place_label,'latitude',v_assignment.latitude,'longitude',v_assignment.longitude,'radius_m',v_assignment.radius_m,
  'start_time',v_shift_start,'active_from',v_assignment.active_from,'active_until',v_assignment.active_until,
  'uses_group_zones',v_has_group,'operating_zones',v_zones),
  'attendance',coalesce(v_attendance,'{"checked_in":false}'::jsonb));
end;$$;
revoke all on function public.get_my_courier_start_assignment() from public,anon;
grant execute on function public.get_my_courier_start_assignment() to authenticated;
notify pgrst,'reload schema';