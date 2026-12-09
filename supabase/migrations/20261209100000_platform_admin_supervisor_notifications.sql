-- Platform owner and permission-scoped supervisor notifications.
-- Additive migration: does not change existing RLS policies or notification delivery channels.

create or replace function private.queue_platform_staff_notification(
  p_event_key text,
  p_category text,
  p_title text,
  p_body text,
  p_target_path text,
  p_required_permissions text[],
  p_payload jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if coalesce(trim(p_event_key), '') = '' then return; end if;

  for v_user_id in
    select a.user_id
      from public.platform_admins a
    union
    select s.user_id
      from public.platform_admin_staff s
     where s.is_active is true
       and coalesce(s.permissions, '{}'::text[]) && coalesce(p_required_permissions, '{}'::text[])
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'platform:' || p_event_key,
      p_category,
      p_title,
      left(coalesce(p_body, ''), 500),
      p_target_path,
      coalesce(p_payload, '{}'::jsonb)
    );
  end loop;
end;
$$;

create or replace function private.notify_platform_new_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.queue_platform_staff_notification(
    'new-profile:' || new.id::text,
    'platform_join',
    'انضم مستخدم جديد إلى معارف',
    coalesce(nullif(new.full_name, ''), 'مستخدم جديد') ||
      case when nullif(new.city, '') is not null then ' · ' || new.city else '' end,
    'admin.html',
    array['users.read','users.review'],
    jsonb_build_object('user_id', new.id, 'city', new.city)
  );
  return new;
end;
$$;

drop trigger if exists maaref_notify_platform_new_profile on public.profiles;
create trigger maaref_notify_platform_new_profile
after insert on public.profiles
for each row execute function private.notify_platform_new_profile();

create or replace function private.notify_platform_new_organization()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.queue_platform_staff_notification(
    'new-organization:' || new.id::text,
    'platform_join',
    'نشاط أو شركة جديدة انضمت إلى معارف',
    left(coalesce(new.name, 'نشاط جديد') ||
      case when new.city is not null then ' · ' || new.city else '' end ||
      case when new.account_type is not null then ' · ' || new.account_type else '' end, 450),
    'admin.html',
    array['organizations.read','organizations.moderate'],
    jsonb_build_object('organization_id', new.id, 'account_type', new.account_type, 'created_by', new.created_by)
  );
  return new;
end;
$$;

drop trigger if exists maaref_notify_platform_new_organization on public.organizations;
create trigger maaref_notify_platform_new_organization
after insert on public.organizations
for each row execute function private.notify_platform_new_organization();

create or replace function private.notify_platform_new_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_name text;
begin
  select o.name into v_org_name
    from public.organizations o
   where o.id = new.organization_id;

  perform private.queue_platform_staff_notification(
    'new-membership:' || new.id::text,
    'platform_join',
    'انضم عضو جديد إلى منشأة',
    left(coalesce(v_org_name, 'منشأة') || ' · ' || coalesce(new.member_role, 'عضو'), 450),
    'admin.html',
    array['organizations.read','organizations.moderate','users.read'],
    jsonb_build_object('membership_id', new.id, 'organization_id', new.organization_id, 'user_id', new.user_id, 'member_role', new.member_role)
  );
  return new;
end;
$$;

drop trigger if exists maaref_notify_platform_new_membership on public.memberships;
create trigger maaref_notify_platform_new_membership
after insert on public.memberships
for each row execute function private.notify_platform_new_membership();

create or replace function private.notify_platform_delivery_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request_title text;
  v_label text;
begin
  if new.status is not distinct from old.status then return new; end if;

  select r.title into v_request_title
    from public.service_requests r
   where r.id = new.delivery_request_id;

  v_label := case new.status
    when 'declined' then 'المندوب اعتذر عن مهمة توصيل'
    when 'failed' then 'تعذر إكمال مهمة توصيل'
    when 'delivered' then 'تم تسليم طلب توصيل'
    when 'picked_up' then 'تم استلام طلب التوصيل'
    when 'heading_to_customer' then 'المندوب في طريقه إلى العميل'
    else 'تغيرت حالة مهمة توصيل إلى ' || coalesce(new.status, 'غير محدد')
  end;

  if new.status in ('declined','failed','delivered','picked_up','heading_to_customer') then
    perform private.queue_platform_staff_notification(
      'delivery-status:' || new.id::text || ':' || new.status,
      case when new.status in ('declined','failed') then 'platform_attention' else 'delivery' end,
      v_label,
      left(coalesce(v_request_title, 'طلب توصيل') || ' · ' || coalesce(new.status, ''), 450),
      'admin.html',
      array['delivery.read','delivery.manage','couriers.read','couriers.manage'],
      jsonb_build_object('assignment_id', new.id, 'request_id', new.delivery_request_id, 'status', new.status)
    );
  end if;
  return new;
end;
$$;

drop trigger if exists maaref_notify_platform_delivery_status on public.delivery_courier_assignments;
create trigger maaref_notify_platform_delivery_status
after update of status on public.delivery_courier_assignments
for each row execute function private.notify_platform_delivery_status();

create or replace function private.notify_platform_bus_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is not distinct from old.status then return new; end if;

  perform private.queue_platform_staff_notification(
    'bus-trip-status:' || new.id::text || ':' || coalesce(new.status, 'unknown'),
    case when new.status in ('cancelled','delayed','failed') then 'platform_attention' else 'transport' end,
    case new.status
      when 'cancelled' then 'تم إلغاء رحلة باص'
      when 'delayed' then 'رحلة باص متأخرة'
      when 'completed' then 'اكتملت رحلة باص'
      when 'active' then 'بدأت رحلة باص'
      else 'تغيرت حالة رحلة باص'
    end,
    left(coalesce(new.route_label, new.service_area, 'رحلة باص') ||
      case when new.driver_name is not null then ' · السائق: ' || new.driver_name else '' end, 450),
    'admin.html',
    array['transport.read','transport.manage','safety.read','safety.manage'],
    jsonb_build_object('trip_id', new.id, 'status', new.status, 'driver_id', new.driver_id)
  );
  return new;
end;
$$;

drop trigger if exists maaref_notify_platform_bus_status on public.bus_trips;
create trigger maaref_notify_platform_bus_status
after update of status on public.bus_trips
for each row execute function private.notify_platform_bus_status();

comment on function private.queue_platform_staff_notification(text,text,text,text,text,text[],jsonb)
is 'Queues platform owner notifications and permission-scoped supervisor notifications for platform events.';
