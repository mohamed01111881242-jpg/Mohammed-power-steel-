\set ON_ERROR_STOP on
-- Runtime-only schema support for the isolated restaurant-ready courier dispatch regression.
alter table public.service_requests
  add column if not exists delivery_priority text not null default 'normal',
  add column if not exists created_at timestamptz not null default now(),
  add column if not exists updated_at timestamptz not null default now();

alter table public.offers
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists accepted_at timestamptz;

alter table public.platform_courier_profiles
  add column if not exists approval_status text not null default 'approved',
  add column if not exists service_areas text[] not null default '{}';

alter table public.platform_delivery_assignments
  add column if not exists offered_at timestamptz,
  add column if not exists responded_at timestamptz,
  add column if not exists picked_up_at timestamptz,
  add column if not exists delivered_at timestamptz;

alter table public.platform_delivery_dispatch_attempts
  add column if not exists assignment_id uuid,
  add column if not exists courier_user_id uuid,
  add column if not exists attempt_number integer,
  add column if not exists outcome text not null default 'offered',
  add column if not exists offered_at timestamptz not null default now(),
  add column if not exists expires_at timestamptz not null default (now()+interval '45 seconds'),
  add column if not exists responded_at timestamptz;

alter table public.restaurant_external_delivery_dispatch
  add column if not exists turn_started_at timestamptz,
  add column if not exists response_deadline_at timestamptz,
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists responded_at timestamptz,
  add column if not exists response_notes text;

create table public.platform_courier_presence(
 user_id uuid primary key,
 is_available boolean not null default false,
 location_permission text not null default 'granted',
 last_seen_at timestamptz not null default now(),
 current_city text,
 current_latitude double precision,
 current_longitude double precision
);

create table public.platform_courier_leave_requests(
 courier_user_id uuid not null,
 status text not null,
 starts_at timestamptz not null,
 ends_at timestamptz not null
);

create table public.courier_zone_group_members(user_id uuid not null,group_id uuid not null);
create table public.courier_zone_groups(id uuid primary key,is_active boolean not null,courier_source text not null);
create table public.courier_operating_zones(group_id uuid not null,is_active boolean not null,polygon_coordinates jsonb);

create table public.platform_delivery_events(
 id uuid primary key default gen_random_uuid(),
 assignment_id uuid not null,
 actor_user_id uuid,
 event_type text not null,
 details jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now()
);

create table public.restaurant_ready_dispatch_sla_calls(
 delivery_request_id uuid not null,
 called_at timestamptz not null default now()
);

create or replace function public.is_platform_courier_scheduled_now(p_user_id uuid)
returns boolean language sql stable as $$ select true $$;

create or replace function private.normalize_maaref_city(p_city text)
returns text language sql immutable as $$ select lower(trim(coalesce(p_city,''))) $$;

create or replace function private.point_in_courier_polygon(
 p_latitude double precision,p_longitude double precision,p_polygon jsonb
) returns boolean language sql immutable as $$ select true $$;

create or replace function private.queue_maaref_notification(
 p_user_id uuid,p_event_key text,p_category text,p_title text,
 p_body text,p_target text,p_payload jsonb
) returns void language plpgsql security definer set search_path=''
as $$ begin return; end $$;

create or replace function private.refresh_restaurant_delivery_partner_sla(
 p_delivery_request_id uuid default null
) returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer:=0;
begin
 insert into public.restaurant_ready_dispatch_sla_calls(delivery_request_id)
 select r.id from public.service_requests r
 where r.request_type='delivery'
  and (p_delivery_request_id is null or r.id=p_delivery_request_id);
 get diagnostics v_count = row_count;
 return v_count;
end $$;


-- Keep the legacy-repair sample out of the dispatch runtime so this test owns
-- one eligible ready delivery and its two sequential courier offers.
update public.delivery_request_pickup_locations
set ready_at=now()+interval '1 day'
where delivery_request_id=(
 select id from public.service_requests
 where parent_request_id='40000000-0000-4000-8000-000000000001'
  and request_type='delivery'
 limit 1
);
