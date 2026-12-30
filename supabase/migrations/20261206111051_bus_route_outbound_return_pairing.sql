
alter table public.bus_routes
 add column if not exists route_group_name text,
 add column if not exists direction text not null default 'outbound',
 add column if not exists paired_route_id uuid references public.bus_routes(id) on delete set null;

alter table public.bus_routes drop constraint if exists bus_routes_direction_check;
alter table public.bus_routes add constraint bus_routes_direction_check check(direction in ('outbound','return'));

create or replace function public.bus_admin_set_route_direction(
 p_route_id uuid,p_route_group_name text,p_direction text,p_paired_route_id uuid default null
) returns boolean language plpgsql security definer set search_path=''
as $$
declare v_route public.bus_routes; v_pair public.bus_routes;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل اتجاه الخط'; end if;
 if p_direction not in ('outbound','return') then raise exception 'اتجاه الخط غير صحيح'; end if;
 if nullif(trim(p_route_group_name),'') is null then raise exception 'اكتب اسم مجموعة الخط ذهاب وعودة'; end if;
 select * into v_route from public.bus_routes where id=p_route_id for update;
 if not found then raise exception 'الخط غير موجود'; end if;
 if p_paired_route_id is not null then
  select * into v_pair from public.bus_routes where id=p_paired_route_id for update;
  if not found or v_pair.id=p_route_id then raise exception 'خط العودة/الذهاب المرتبط غير صالح'; end if;
  if v_pair.route_group_name is distinct from trim(p_route_group_name) then raise exception 'يجب أن يكون الخطان داخل نفس مجموعة الذهاب والعودة'; end if;
  if v_pair.direction=p_direction then raise exception 'الخط المرتبط يجب أن يكون في الاتجاه العكسي'; end if;
  if v_pair.service_area<>v_route.service_area then raise exception 'الخط المرتبط يجب أن يكون في نفس منطقة التشغيل'; end if;
  update public.bus_routes set paired_route_id=p_route_id,updated_at=now() where id=v_pair.id;
 end if;
 update public.bus_routes set route_group_name=trim(p_route_group_name),direction=p_direction,paired_route_id=p_paired_route_id,updated_at=now() where id=p_route_id;
 return true;
end; $$;
grant execute on function public.bus_admin_set_route_direction(uuid,text,text,uuid) to authenticated;
