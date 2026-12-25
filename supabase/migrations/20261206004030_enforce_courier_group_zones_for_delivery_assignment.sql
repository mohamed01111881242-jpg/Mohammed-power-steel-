create or replace function private.enforce_courier_operating_zone_assignment()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 v_source text;v_org uuid;v_lat double precision;v_lng double precision;v_has_group boolean;
begin
 if tg_table_name='platform_delivery_assignments' then
  v_source:='platform';v_org:=null;
 else
  v_source:='company';v_org:=new.provider_organization_id;
 end if;
 select exists(select 1 from public.courier_zone_group_members m join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  where m.user_id=new.courier_user_id and g.courier_source=v_source and g.organization_id is not distinct from v_org) into v_has_group;
 if not v_has_group then return new;end if;
 select rd.pickup_latitude,rd.pickup_longitude into v_lat,v_lng from public.delivery_route_details rd where rd.delivery_request_id=new.delivery_request_id;
 if v_lat is null or v_lng is null then raise exception 'لا يمكن إسناد الطلب لهذا المندوب قبل تحديد موقع الاستلام على الخريطة';end if;
 if not exists(
  select 1 from public.courier_zone_group_members m
  join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  join public.courier_operating_zones z on z.group_id=g.id and z.is_active
  where m.user_id=new.courier_user_id and g.courier_source=v_source and g.organization_id is not distinct from v_org
   and private.point_in_courier_polygon(v_lat,v_lng,z.polygon_coordinates)
 ) then raise exception 'موقع استلام الطلب خارج جميع مناطق تشغيل مجموعة هذا المندوب';end if;
 return new;
end;$$;
drop trigger if exists trg_enforce_platform_courier_operating_zone on public.platform_delivery_assignments;
create trigger trg_enforce_platform_courier_operating_zone
before insert or update of courier_user_id on public.platform_delivery_assignments
for each row execute function private.enforce_courier_operating_zone_assignment();
drop trigger if exists trg_enforce_company_courier_operating_zone on public.delivery_courier_assignments;
create trigger trg_enforce_company_courier_operating_zone
before insert or update of courier_user_id,provider_organization_id on public.delivery_courier_assignments
for each row execute function private.enforce_courier_operating_zone_assignment();