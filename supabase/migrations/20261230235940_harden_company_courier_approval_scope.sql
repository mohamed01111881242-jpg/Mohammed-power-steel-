-- Ensure platform approval is checked against the exact delivery company
-- and the company's own active/suspended decision, on every relevant write.
begin;

-- Only registered delivery-company couriers enter the review queue.
update public.memberships m
set courier_platform_approval_status = 'pending',
    courier_platform_reviewed_by = null,
    courier_platform_reviewed_at = null,
    courier_platform_review_note = ''
from public.organizations o
where o.id = m.organization_id
  and o.account_type = 'delivery_company'
  and m.member_role = 'staff'
  and exists (
    select 1 from public.delivery_courier_profiles cp
    where cp.organization_id = m.organization_id
      and cp.courier_user_id = m.user_id
  );

update public.delivery_courier_presence p
set is_available = false, updated_at = now()
where exists (
  select 1
  from public.delivery_courier_profiles cp
  join public.memberships m
    on m.organization_id = cp.organization_id
   and m.user_id = cp.courier_user_id
   and m.member_role = 'staff'
  where cp.organization_id = p.organization_id
    and cp.courier_user_id = p.user_id
    and m.courier_platform_approval_status is distinct from 'approved'
);

-- Company courier event history already exists; extend its event vocabulary
-- so platform review decisions are append-only events, not only mutable fields.
alter table public.delivery_courier_profile_events
  drop constraint if exists delivery_courier_profile_events_event_type_check;
alter table public.delivery_courier_profile_events
  add constraint delivery_courier_profile_events_event_type_check
  check (event_type in (
    'profile_created','profile_updated','suspended','reactivated',
    'platform_approved','platform_rejected','platform_suspended'
  ));

create or replace function public.enforce_delivery_company_courier_platform_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_account_type text;
  v_approval text;
  v_company_status text;
begin
  if tg_table_name = 'delivery_courier_presence' then
    select o.account_type, m.courier_platform_approval_status, cp.company_status
      into v_account_type, v_approval, v_company_status
    from public.organizations o
    left join public.memberships m
      on m.organization_id = o.id
     and m.user_id = new.user_id
     and m.member_role = 'staff'
    left join public.delivery_courier_profiles cp
      on cp.organization_id = o.id
     and cp.courier_user_id = new.user_id
    where o.id = new.organization_id;

    if v_account_type = 'delivery_company'
       and new.is_available
       and (v_approval is distinct from 'approved'
         or v_company_status is distinct from 'active') then
      raise exception 'مندوب شركة التوصيل يحتاج موافقة الشركة واعتماد إدارة معارف قبل تفعيل التوفر'
        using errcode = '42501';
    end if;
    return new;
  end if;

  select o.account_type, m.courier_platform_approval_status, cp.company_status
    into v_account_type, v_approval, v_company_status
  from public.organizations o
  left join public.memberships m
    on m.organization_id = o.id
   and m.user_id = new.courier_user_id
   and m.member_role = 'staff'
  left join public.delivery_courier_profiles cp
    on cp.organization_id = o.id
   and cp.courier_user_id = new.courier_user_id
  where o.id = new.provider_organization_id;

  if v_account_type = 'delivery_company'
     and (v_approval is distinct from 'approved'
       or v_company_status is distinct from 'active')
     and new.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    raise exception 'مندوب شركة التوصيل لا يمكنه استقبال أو تنفيذ المهام قبل موافقة الشركة واعتماد إدارة معارف'
      using errcode = '42501';
  end if;
  return new;
end;
$function$;

drop trigger if exists delivery_company_courier_platform_approval_presence
  on public.delivery_courier_presence;
create trigger delivery_company_courier_platform_approval_presence
before insert or update of is_available, organization_id, user_id
on public.delivery_courier_presence
for each row execute function public.enforce_delivery_company_courier_platform_approval();

drop trigger if exists delivery_company_courier_platform_approval_assignment
  on public.delivery_courier_assignments;
create trigger delivery_company_courier_platform_approval_assignment
before insert or update of status, courier_user_id, provider_organization_id
on public.delivery_courier_assignments
for each row execute function public.enforce_delivery_company_courier_platform_approval();

revoke all on function public.enforce_delivery_company_courier_platform_approval() from public, anon, authenticated;

create or replace function public.admin_list_pending_company_courier_approvals()
returns table (
  organization_id uuid,
  organization_name text,
  user_id uuid,
  display_name text,
  email text,
  phone text,
  member_role text,
  approval_status text,
  requested_at timestamptz,
  reviewed_at timestamptz,
  review_note text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not public.admin_check_platform_permission('couriers.read') then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  return query
  select m.organization_id, o.name, m.user_id,
    coalesce(cp.display_name, p.full_name, u.email, 'مندوب شركة'),
    u.email::text, coalesce(cp.phone, p.phone, ''),
    m.member_role, m.courier_platform_approval_status,
    m.created_at, m.courier_platform_reviewed_at, m.courier_platform_review_note
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  join public.delivery_courier_profiles cp
    on cp.organization_id = m.organization_id
   and cp.courier_user_id = m.user_id
  join auth.users u on u.id = m.user_id
  left join public.profiles p on p.id = m.user_id
  where o.account_type = 'delivery_company'
    and m.member_role = 'staff'
  order by case m.courier_platform_approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,
    m.created_at desc;
end;
$function$;

create or replace function public.admin_review_company_courier_approval(
  p_organization_id uuid,
  p_user_id uuid,
  p_decision text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old_status text;
begin
  if not public.admin_check_platform_permission('couriers.manage') then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected','suspended') then
    raise exception 'Invalid courier approval decision' using errcode='22023';
  end if;

  select m.courier_platform_approval_status into v_old_status
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  join public.delivery_courier_profiles cp
    on cp.organization_id = m.organization_id
   and cp.courier_user_id = m.user_id
  where m.organization_id = p_organization_id
    and m.user_id = p_user_id
    and o.account_type = 'delivery_company'
    and m.member_role = 'staff'
  for update of m;

  if not found then
    raise exception 'Company courier membership not found' using errcode='P0002';
  end if;

  update public.memberships m
  set courier_platform_approval_status = p_decision,
      courier_platform_reviewed_by = (select auth.uid()),
      courier_platform_reviewed_at = now(),
      courier_platform_review_note = coalesce(p_note,'')
  where m.organization_id = p_organization_id
    and m.user_id = p_user_id
    and m.member_role = 'staff';

  if p_decision <> 'approved' then
    update public.delivery_courier_presence
    set is_available = false, updated_at = now()
    where organization_id = p_organization_id and user_id = p_user_id;
  end if;

  insert into public.delivery_courier_profile_events(
    organization_id,courier_user_id,actor_user_id,event_type,details
  ) values (
    p_organization_id,p_user_id,(select auth.uid()),
    case p_decision when 'approved' then 'platform_approved'
      when 'rejected' then 'platform_rejected' else 'platform_suspended' end,
    jsonb_build_object('previous_status',v_old_status,'new_status',p_decision,
      'review_note',coalesce(p_note,''),'reviewed_at',now())
  );

  return jsonb_build_object('status',p_decision,'organization_id',p_organization_id,'user_id',p_user_id);
end;
$function$;

revoke all on function public.admin_list_pending_company_courier_approvals() from public, anon;
revoke all on function public.admin_review_company_courier_approval(uuid,uuid,text,text) from public, anon;
grant execute on function public.admin_list_pending_company_courier_approvals() to authenticated;
grant execute on function public.admin_review_company_courier_approval(uuid,uuid,text,text) to authenticated;

commit;
