create or replace function public.admin_assign_courier_zone_group_weekly(p_group_id uuid,p_start_time time)
returns integer language plpgsql security definer set search_path=''
as $$
declare
 v_group public.courier_zone_groups%rowtype;v_zone public.courier_operating_zones%rowtype;
 v_lat double precision;v_lng double precision;v_count integer:=0;v_member record;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';end if;
 select * into v_group from public.courier_zone_groups where id=p_group_id and is_active;
 if v_group.id is null then raise exception 'مجموعة المندوبين غير موجودة أو متوقفة';end if;
 select * into v_zone from public.courier_operating_zones where group_id=p_group_id and is_active order by created_at limit 1;
 if v_zone.id is null then raise exception 'ارسم نطاقًا نشطًا واحدًا على الأقل قبل التكليف الأسبوعي';end if;
 select avg((p->>1)::double precision),avg((p->>0)::double precision) into v_lat,v_lng
 from jsonb_array_elements(v_zone.polygon_coordinates) p;
 if v_lat is null or v_lng is null then raise exception 'تعذر تحديد مركز النطاق';end if;
 for v_member in select user_id from public.courier_zone_group_members where group_id=p_group_id loop
  perform public.admin_assign_courier_start_location(v_member.user_id,v_group.courier_source,v_group.organization_id,
   v_group.name,v_lat,v_lng,100,p_start_time);
  v_count:=v_count+1;
 end loop;
 if v_count=0 then raise exception 'المجموعة لا تحتوي على مناديب';end if;
 return v_count;
end;
$$;
revoke all on function public.admin_assign_courier_zone_group_weekly(uuid,time) from public,anon;
grant execute on function public.admin_assign_courier_zone_group_weekly(uuid,time) to authenticated;
notify pgrst,'reload schema';