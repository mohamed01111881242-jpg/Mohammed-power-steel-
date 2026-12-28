-- Preserve admin-defined courier shift start points and attach a canonical place ID without moving them.
-- Group supervisors are explicitly assigned by platform administration.
do $$
begin
  if to_regclass('public.courier_zone_groups') is not null then
    alter table public.courier_zone_groups
      add column if not exists supervisor_user_id uuid references auth.users(id) on delete set null;
    comment on column public.courier_zone_groups.supervisor_user_id is
      'Admin-assigned supervisor for this courier group; independent of courier membership and operating-zone polygons.';
  end if;
  if to_regclass('public.courier_start_assignments') is not null then
    alter table public.courier_start_assignments
      add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
    comment on column public.courier_start_assignments.geo_city_place_id is
      'Canonical city/administrative place for the admin-selected shift start point. Latitude, longitude, radius, label, dates and start_time remain authoritative and are never recalculated by this migration.';
    drop trigger if exists validate_egypt_geo_place_reference on public.courier_start_assignments;
    create trigger validate_egypt_geo_place_reference
      before insert or update of geo_city_place_id on public.courier_start_assignments
      for each row execute function private.validate_egypt_geo_place_reference('geo_city_place_id');
  end if;
end $$;

create or replace function public.admin_set_courier_zone_group_supervisor(
  p_group_id uuid,
  p_supervisor_user_id uuid
)
returns boolean
language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_group_id is null then raise exception 'مجموعة المندوبين مطلوبة'; end if;
  if p_supervisor_user_id is not null and not exists(
    select 1 from public.courier_zone_group_members
    where group_id=p_group_id and user_id=p_supervisor_user_id
  ) then
    raise exception 'يجب أن يكون مشرف المجموعة عضوًا بها أولًا' using errcode='23514';
  end if;
  update public.courier_zone_groups
    set supervisor_user_id=p_supervisor_user_id,updated_at=now()
    where id=p_group_id;
  if not found then raise exception 'مجموعة المندوبين غير موجودة'; end if;
  return true;
end;
$$;
revoke all on function public.admin_set_courier_zone_group_supervisor(uuid,uuid) from public,anon;
grant execute on function public.admin_set_courier_zone_group_supervisor(uuid,uuid) to authenticated;
notify pgrst,'reload schema';
