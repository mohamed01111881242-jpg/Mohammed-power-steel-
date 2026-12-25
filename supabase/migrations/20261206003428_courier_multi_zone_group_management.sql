create table if not exists public.courier_zone_groups(
 id uuid primary key default gen_random_uuid(),
 name text not null check(length(trim(name)) between 2 and 100),
 courier_source text not null check(courier_source in ('platform','company')),
 organization_id uuid references public.organizations(id) on delete cascade,
 description text,
 is_active boolean not null default true,
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((courier_source='platform' and organization_id is null) or (courier_source='company' and organization_id is not null))
);
create table if not exists public.courier_operating_zones(
 id uuid primary key default gen_random_uuid(),
 group_id uuid not null references public.courier_zone_groups(id) on delete cascade,
 name text not null check(length(trim(name)) between 2 and 100),
 polygon_coordinates jsonb not null,
 color text not null default '#2563eb',
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table if not exists public.courier_zone_group_members(
 group_id uuid not null references public.courier_zone_groups(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(),
 primary key(group_id,user_id)
);
create index if not exists courier_operating_zones_group_idx on public.courier_operating_zones(group_id,is_active);
create index if not exists courier_zone_members_user_idx on public.courier_zone_group_members(user_id);
alter table public.courier_zone_groups enable row level security;
alter table public.courier_operating_zones enable row level security;
alter table public.courier_zone_group_members enable row level security;
revoke all on public.courier_zone_groups,public.courier_operating_zones,public.courier_zone_group_members from anon,authenticated;
create or replace function private.point_in_courier_polygon(p_lat double precision,p_lng double precision,p_coordinates jsonb)
returns boolean language plpgsql immutable set search_path=''
as $$
declare
 v_i integer:=0;v_j integer;v_n integer;v_xi double precision;v_yi double precision;v_xj double precision;v_yj double precision;v_inside boolean:=false;v_point jsonb;
begin
 if jsonb_typeof(p_coordinates)<>'array' or jsonb_array_length(p_coordinates)<4 then return false; end if;
 v_n:=jsonb_array_length(p_coordinates);v_j:=v_n-1;
 for v_i in 0..v_n-1 loop
  v_point:=p_coordinates->v_i;v_xi:=(v_point->>0)::double precision;v_yi:=(v_point->>1)::double precision;
  v_point:=p_coordinates->v_j;v_xj:=(v_point->>0)::double precision;v_yj:=(v_point->>1)::double precision;
  if ((v_yi>p_lat)<>(v_yj>p_lat)) and
    (p_lng < (v_xj-v_xi)*(p_lat-v_yi)/nullif(v_yj-v_yi,0)+v_xi) then v_inside:=not v_inside; end if;
  v_j:=v_i;
 end loop;
 return v_inside;
exception when others then return false;
end;
$$;
create or replace function public.admin_save_courier_zone_group(
 p_name text,p_source text,p_organization_id uuid,p_description text,p_member_ids uuid[]
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_uid uuid;v_count integer:=0;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if length(trim(coalesce(p_name,''))) not between 2 and 100 then raise exception 'اسم المجموعة مطلوب'; end if;
 if p_source not in ('platform','company') then raise exception 'نوع المجموعة غير صحيح'; end if;
 if p_source='platform' and p_organization_id is not null then raise exception 'المجموعة الحرة لا ترتبط بشركة'; end if;
 if p_source='company' and not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then raise exception 'شركة التوصيل غير موجودة'; end if;
 insert into public.courier_zone_groups(name,courier_source,organization_id,description,created_by)
 values(trim(p_name),p_source,p_organization_id,nullif(trim(coalesce(p_description,'')),''),auth.uid())
 returning id into v_id;
 foreach v_uid in array coalesce(p_member_ids,'{}'::uuid[]) loop
  if p_source='platform' then
   if not exists(select 1 from public.platform_courier_profiles where user_id=v_uid) then raise exception 'أحد الأعضاء ليس مندوبًا حرًا مسجلًا'; end if;
  else
   if not exists(select 1 from public.memberships where user_id=v_uid and organization_id=p_organization_id and member_role='staff') then raise exception 'أحد الأعضاء ليس مندوبًا في الشركة المختارة'; end if;
  end if;
  insert into public.courier_zone_group_members(group_id,user_id) values(v_id,v_uid) on conflict do nothing;
  v_count:=v_count+1;
 end loop;
 return v_id;
end;
$$;
create or replace function public.admin_save_courier_operating_zone(
 p_group_id uuid,p_name text,p_polygon_coordinates jsonb,p_color text default '#2563eb'
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_source text;v_org uuid;v_pt jsonb;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if jsonb_typeof(p_polygon_coordinates)<>'array' or jsonb_array_length(p_polygon_coordinates)<4 then raise exception 'ارسم نطاقًا مغلقًا بثلاث نقاط على الأقل'; end if;
 if not exists(select 1 from public.courier_zone_groups where id=p_group_id and is_active) then raise exception 'مجموعة المندوبين غير موجودة أو متوقفة'; end if;
 for v_pt in select value from jsonb_array_elements(p_polygon_coordinates) loop
  if jsonb_typeof(v_pt)<>'array' or jsonb_array_length(v_pt)<2 or
    (v_pt->>0)::double precision not between -180 and 180 or (v_pt->>1)::double precision not between -90 and 90 then
   raise exception 'إحداثيات حدود النطاق غير صحيحة';
  end if;
 end loop;
 insert into public.courier_operating_zones(group_id,name,polygon_coordinates,color)
 values(p_group_id,trim(p_name),p_polygon_coordinates,coalesce(nullif(p_color,''),'#2563eb'))
 returning id into v_id;
 return v_id;
end;
$$;
create or replace function public.admin_list_courier_zone_groups()
returns table(group_id uuid,group_name text,courier_source text,organization_id uuid,organization_name text,description text,is_active boolean,member_count bigint,zones jsonb,members jsonb)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select g.id,g.name,g.courier_source,g.organization_id,o.name,g.description,g.is_active,
  (select count(*) from public.courier_zone_group_members m where m.group_id=g.id),
  coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'name',z.name,'coordinates',z.polygon_coordinates,'color',z.color,'is_active',z.is_active) order by z.created_at)
   from public.courier_operating_zones z where z.group_id=g.id),'[]'::jsonb),
  coalesce((select jsonb_agg(jsonb_build_object('user_id',m.user_id,'display_name',coalesce(nullif(cp.display_name,''),nullif(pp.display_name,''),u.email::text)) order by u.email)
   from public.courier_zone_group_members m join auth.users u on u.id=m.user_id
   left join public.delivery_courier_profiles cp on cp.courier_user_id=m.user_id and cp.organization_id=g.organization_id
   left join public.platform_courier_profiles pp on pp.user_id=m.user_id
   where m.group_id=g.id),'[]'::jsonb)
 from public.courier_zone_groups g left join public.organizations o on o.id=g.organization_id
 order by g.created_at desc;
end;
$$;
create or replace function public.admin_toggle_courier_zone(
 p_zone_id uuid,p_is_active boolean
) returns boolean language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 update public.courier_operating_zones set is_active=p_is_active,updated_at=now() where id=p_zone_id;
 if not found then raise exception 'النطاق غير موجود'; end if;
 return true;
end;
$$;
revoke all on function public.admin_save_courier_zone_group(text,text,uuid,text,uuid[]) from public,anon;
revoke all on function public.admin_save_courier_operating_zone(uuid,text,jsonb,text) from public,anon;
revoke all on function public.admin_list_courier_zone_groups() from public,anon;
revoke all on function public.admin_toggle_courier_zone(uuid,boolean) from public,anon;
grant execute on function public.admin_save_courier_zone_group(text,text,uuid,text,uuid[]) to authenticated;
grant execute on function public.admin_save_courier_operating_zone(uuid,text,jsonb,text) to authenticated;
grant execute on function public.admin_list_courier_zone_groups() to authenticated;
grant execute on function public.admin_toggle_courier_zone(uuid,boolean) to authenticated;
notify pgrst,'reload schema';