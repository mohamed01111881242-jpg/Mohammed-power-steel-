
create table if not exists public.delivery_courier_profiles (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null default '',
  phone text not null default '',
  vehicle_type text not null default '',
  vehicle_model text not null default '',
  vehicle_color text not null default '',
  vehicle_plate text not null default '',
  service_areas text[] not null default '{}',
  company_notes text not null default '',
  company_status text not null default 'active' check (company_status in ('active','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (organization_id,courier_user_id),
  check (char_length(display_name) <= 120),
  check (char_length(phone) <= 40),
  check (char_length(vehicle_type) <= 60),
  check (char_length(vehicle_model) <= 100),
  check (char_length(vehicle_color) <= 40),
  check (char_length(vehicle_plate) <= 40),
  check (char_length(company_notes) <= 1000)
);
create table if not exists public.delivery_courier_profile_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete cascade,
  actor_user_id uuid not null references auth.users(id),
  event_type text not null check (event_type in ('profile_created','profile_updated','suspended','reactivated')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists delivery_courier_profiles_org_status_idx
  on public.delivery_courier_profiles(organization_id,company_status);
create index if not exists delivery_courier_profile_events_org_user_idx
  on public.delivery_courier_profile_events(organization_id,courier_user_id,created_at desc);
alter table public.delivery_courier_profiles enable row level security;
alter table public.delivery_courier_profile_events enable row level security;
revoke all on public.delivery_courier_profiles from anon, authenticated;
revoke all on public.delivery_courier_profile_events from anon, authenticated;

create or replace function public.save_company_courier_profile(
  p_organization_id uuid,
  p_courier_user_id uuid,
  p_display_name text default '',
  p_phone text default '',
  p_vehicle_type text default '',
  p_vehicle_model text default '',
  p_vehicle_color text default '',
  p_vehicle_plate text default '',
  p_service_areas text[] default '{}',
  p_company_notes text default ''
) returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare v_old public.delivery_courier_profiles%rowtype; v_event text;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
   raise exception 'Company manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=p_courier_user_id and m.member_role='staff') then
   raise exception 'Courier is not an active member of this company';
 end if;
 select * into v_old from public.delivery_courier_profiles
 where organization_id=p_organization_id and courier_user_id=p_courier_user_id for update;
 v_event := case when v_old.courier_user_id is null then 'profile_created' else 'profile_updated' end;
 insert into public.delivery_courier_profiles(
  organization_id,courier_user_id,display_name,phone,vehicle_type,vehicle_model,vehicle_color,vehicle_plate,service_areas,company_notes,updated_at
 ) values (
  p_organization_id,p_courier_user_id,left(coalesce(p_display_name,''),120),left(coalesce(p_phone,''),40),
  left(coalesce(p_vehicle_type,''),60),left(coalesce(p_vehicle_model,''),100),left(coalesce(p_vehicle_color,''),40),
  left(coalesce(p_vehicle_plate,''),40),
  coalesce((select array_agg(left(trim(x),80)) from unnest(coalesce(p_service_areas,'{}')) x where trim(x)<>''),'{}'),
  left(coalesce(p_company_notes,''),1000),now()
 )
 on conflict(organization_id,courier_user_id) do update set
  display_name=excluded.display_name,phone=excluded.phone,vehicle_type=excluded.vehicle_type,
  vehicle_model=excluded.vehicle_model,vehicle_color=excluded.vehicle_color,vehicle_plate=excluded.vehicle_plate,
  service_areas=excluded.service_areas,company_notes=excluded.company_notes,updated_at=now();
 insert into public.delivery_courier_profile_events(organization_id,courier_user_id,actor_user_id,event_type)
 values(p_organization_id,p_courier_user_id,(select auth.uid()),v_event);
 return jsonb_build_object('success',true);
end;
$function$;

create or replace function public.list_company_courier_profiles(p_organization_id uuid)
returns table(
 courier_user_id uuid,email text,display_name text,phone text,vehicle_type text,vehicle_model text,
 vehicle_color text,vehicle_plate text,service_areas text[],company_notes text,company_status text,
 updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,coalesce(p.display_name,''),coalesce(p.phone,''),
  coalesce(p.vehicle_type,''),coalesce(p.vehicle_model,''),coalesce(p.vehicle_color,''),
  coalesce(p.vehicle_plate,''),coalesce(p.service_areas,'{}'::text[]),coalesce(p.company_notes,''),
  coalesce(p.company_status,'active'),p.updated_at
 from public.memberships m
 join auth.users u on u.id=m.user_id
 left join public.delivery_courier_profiles p on p.organization_id=m.organization_id and p.courier_user_id=m.user_id
 where m.organization_id=p_organization_id and m.member_role='staff'
 order by coalesce(nullif(p.display_name,''),u.email::text);
end;
$function$;

create or replace function public.set_company_courier_status(
 p_organization_id uuid,p_courier_user_id uuid,p_status text,p_reason text default null
) returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare v_old text;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if p_status not in ('active','suspended') then raise exception 'Invalid courier status'; end if;
 if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=p_courier_user_id and m.member_role='staff') then
  raise exception 'Courier is not an active member of this company';
 end if;
 select company_status into v_old from public.delivery_courier_profiles
 where organization_id=p_organization_id and courier_user_id=p_courier_user_id for update;
 insert into public.delivery_courier_profiles(organization_id,courier_user_id,company_status)
 values(p_organization_id,p_courier_user_id,p_status)
 on conflict(organization_id,courier_user_id) do update set company_status=excluded.company_status,updated_at=now();
 if p_status='suspended' then
  update public.delivery_courier_presence set is_available=false,updated_at=now()
  where organization_id=p_organization_id and user_id=p_courier_user_id;
 end if;
 insert into public.delivery_courier_profile_events(organization_id,courier_user_id,actor_user_id,event_type,details)
 values(p_organization_id,p_courier_user_id,(select auth.uid()),
  case when p_status='suspended' then 'suspended' else 'reactivated' end,
  jsonb_build_object('previous_status',coalesce(v_old,'active'),'reason',left(coalesce(p_reason,''),500)));
 return jsonb_build_object('success',true,'status',p_status);
end;
$function$;

revoke all on function public.save_company_courier_profile(uuid,uuid,text,text,text,text,text,text,text[],text) from public,anon;
revoke all on function public.list_company_courier_profiles(uuid) from public,anon;
revoke all on function public.set_company_courier_status(uuid,uuid,text,text) from public,anon;
grant execute on function public.save_company_courier_profile(uuid,uuid,text,text,text,text,text,text,text[],text) to authenticated;
grant execute on function public.list_company_courier_profiles(uuid) to authenticated;
grant execute on function public.set_company_courier_status(uuid,uuid,text,text) to authenticated;
