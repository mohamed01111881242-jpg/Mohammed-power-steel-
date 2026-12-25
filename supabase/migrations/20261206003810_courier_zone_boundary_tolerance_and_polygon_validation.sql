create or replace function private.point_in_courier_polygon(p_lat double precision,p_lng double precision,p_coordinates jsonb)
returns boolean language plpgsql immutable set search_path=''
as $$
declare
 v_i integer:=0;v_j integer;v_n integer;v_xi double precision;v_yi double precision;v_xj double precision;v_yj double precision;
 v_inside boolean:=false;v_point jsonb;v_px double precision;v_py double precision;v_dx double precision;v_dy double precision;v_t double precision;v_dist double precision;
begin
 if jsonb_typeof(p_coordinates)<>'array' or jsonb_array_length(p_coordinates)<4 then return false;end if;
 v_n:=jsonb_array_length(p_coordinates);v_j:=v_n-1;
 for v_i in 0..v_n-1 loop
  v_point:=p_coordinates->v_i;v_xi:=(v_point->>0)::double precision;v_yi:=(v_point->>1)::double precision;
  v_point:=p_coordinates->v_j;v_xj:=(v_point->>0)::double precision;v_yj:=(v_point->>1)::double precision;
  v_px:=(p_lng-v_xi)*111320*cos(radians(p_lat));v_py:=(p_lat-v_yi)*110540;
  v_dx:=(v_xj-v_xi)*111320*cos(radians(p_lat));v_dy:=(v_yj-v_yi)*110540;
  if (v_dx*v_dx+v_dy*v_dy)>0 then v_t:=greatest(0,least(1,(v_px*v_dx+v_py*v_dy)/(v_dx*v_dx+v_dy*v_dy)));else v_t:=0;end if;
  v_dist:=sqrt(power(v_px-v_t*v_dx,2)+power(v_py-v_t*v_dy,2));
  if v_dist<=12 then return true;end if;
  if ((v_yi>p_lat)<>(v_yj>p_lat)) and (p_lng < (v_xj-v_xi)*(p_lat-v_yi)/nullif(v_yj-v_yi,0)+v_xi) then v_inside:=not v_inside;end if;
  v_j:=v_i;
 end loop;
 return v_inside;
exception when others then return false;
end;$$;
create or replace function public.admin_save_courier_operating_zone(p_group_id uuid,p_name text,p_polygon_coordinates jsonb,p_color text default '#2563eb')
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_pt jsonb;v_count integer;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';end if;
 if length(trim(coalesce(p_name,''))) not between 2 and 100 then raise exception 'اسم النطاق مطلوب';end if;
 if jsonb_typeof(p_polygon_coordinates)<>'array' then raise exception 'بيانات رسم النطاق غير صحيحة';end if;
 v_count:=jsonb_array_length(p_polygon_coordinates);
 if v_count<4 or v_count>500 then raise exception 'النطاق يحتاج 3 نقاط على الأقل ولا يسمح بأكثر من 499 نقطة';end if;
 if p_polygon_coordinates->0 is distinct from p_polygon_coordinates->(v_count-1) then raise exception 'يجب إغلاق حدود النطاق بالعودة إلى نقطة البداية';end if;
 if not exists(select 1 from public.courier_zone_groups where id=p_group_id and is_active) then raise exception 'مجموعة المندوبين غير موجودة أو متوقفة';end if;
 for v_pt in select value from jsonb_array_elements(p_polygon_coordinates) loop
  if jsonb_typeof(v_pt)<>'array' or jsonb_array_length(v_pt)<2 or (v_pt->>0)::double precision not between -180 and 180 or (v_pt->>1)::double precision not between -90 and 90 then raise exception 'إحداثيات حدود النطاق غير صحيحة';end if;
 end loop;
 insert into public.courier_operating_zones(group_id,name,polygon_coordinates,color) values(p_group_id,trim(p_name),p_polygon_coordinates,coalesce(nullif(p_color,''),'#2563eb')) returning id into v_id;
 return v_id;
end;$$;
notify pgrst,'reload schema';