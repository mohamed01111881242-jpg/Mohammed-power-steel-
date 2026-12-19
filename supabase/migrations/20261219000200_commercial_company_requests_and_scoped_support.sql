-- Commercial company request workflow with scoped support grants, approvals and append-only audit.
-- Additive only: no production data is modified by this migration until it is applied.

create table if not exists public.platform_staff_commercial_grants (
  id uuid primary key default gen_random_uuid(),
  staff_user_id uuid not null references public.platform_admin_staff(user_id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  permissions text[] not null default '{}',
  is_active boolean not null default true,
  valid_from timestamptz not null default now(),
  valid_until timestamptz,
  granted_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(staff_user_id, organization_id),
  check (valid_until is null or valid_until > valid_from),
  check (permissions <@ array[
    'commercial.company.read',
    'commercial.requests.read',
    'commercial.requests.prepare',
    'commercial.requests.approve',
  ]::text[])
);
create index if not exists platform_staff_commercial_grants_scope_idx
  on public.platform_staff_commercial_grants(organization_id, staff_user_id)
  where is_active = true;
alter table public.platform_staff_commercial_grants enable row level security;
revoke all on public.platform_staff_commercial_grants from anon, authenticated;

create table if not exists public.commercial_company_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  requester_user_id uuid not null references auth.users(id) on delete restrict,
  request_type text not null check (request_type in (
    'add_restaurant','add_branch','add_service','add_feature','change','technical_issue'
  )),
  subject text not null check (char_length(trim(subject)) between 4 and 160),
  details text not null check (char_length(trim(details)) between 1 and 4000),
  requested_data jsonb not null default '{}'::jsonb check (jsonb_typeof(requested_data) = 'object'),
  status text not null default 'submitted' check (status in (
    'submitted','approved','in_progress','waiting_company','ready_for_review',
    'approved_for_activation','rejected','cancelled'
  )),
  priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  assigned_to uuid references auth.users(id) on delete set null,
  reviewed_by uuid references auth.users(id) on delete set null,
  review_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz
);
create index if not exists commercial_company_requests_org_idx
  on public.commercial_company_requests(organization_id, updated_at desc);
create index if not exists commercial_company_requests_queue_idx
  on public.commercial_company_requests(status, priority, created_at)
  where status not in ('approved_for_activation','rejected','cancelled');

create table if not exists public.commercial_company_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.commercial_company_requests(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  old_status text,
  new_status text,
  note text,
  event_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists commercial_company_request_events_idx
  on public.commercial_company_request_events(request_id, created_at);

create table if not exists public.commercial_company_request_attachments (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.commercial_company_requests(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  object_path text not null unique,
  file_name text not null check (char_length(file_name) between 1 and 180),
  content_type text not null,
  size_bytes bigint not null check (size_bytes between 1 and 10485760),
  created_at timestamptz not null default now()
);

create table if not exists public.commercial_company_request_messages (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.commercial_company_requests(id) on delete restrict,
  sender_user_id uuid not null references auth.users(id) on delete restrict,
  sender_role text not null check (sender_role in ('requester','agent','supervisor')),
  body text not null check (char_length(trim(body)) between 1 and 4000),
  is_internal boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists commercial_company_request_messages_idx
  on public.commercial_company_request_messages(request_id,created_at);

alter table public.commercial_company_requests enable row level security;
alter table public.commercial_company_request_events enable row level security;
alter table public.commercial_company_request_attachments enable row level security;
alter table public.commercial_company_request_messages enable row level security;
revoke all on public.commercial_company_requests, public.commercial_company_request_events,
  public.commercial_company_request_attachments, public.commercial_company_request_messages from anon, authenticated;
drop policy if exists commercial_company_requests_no_direct_access on public.commercial_company_requests;
create policy commercial_company_requests_no_direct_access on public.commercial_company_requests
  for all to authenticated using (false) with check (false);
drop policy if exists commercial_company_request_events_no_direct_access on public.commercial_company_request_events;
create policy commercial_company_request_events_no_direct_access on public.commercial_company_request_events
  for all to authenticated using (false) with check (false);
drop policy if exists commercial_company_request_attachments_no_direct_access on public.commercial_company_request_attachments;
create policy commercial_company_request_attachments_no_direct_access on public.commercial_company_request_attachments
  for all to authenticated using (false) with check (false);
drop policy if exists commercial_company_request_messages_no_direct_access on public.commercial_company_request_messages;
create policy commercial_company_request_messages_no_direct_access on public.commercial_company_request_messages
  for all to authenticated using (false) with check (false);

create or replace function private.has_commercial_company_permission(
  p_organization_id uuid,
  p_permission text
) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    private.is_platform_admin()
    or exists (
      select 1
      from public.platform_admin_staff s
      join public.platform_staff_commercial_grants g on g.staff_user_id = s.user_id
      where s.user_id = (select auth.uid())
        and s.is_active
        and g.organization_id = p_organization_id
        and g.is_active
        and g.valid_from <= now()
        and (g.valid_until is null or g.valid_until > now())
        and p_permission = any(g.permissions)
    ),
    false
  );
$$;
revoke all on function private.has_commercial_company_permission(uuid,text) from public, anon, authenticated;
grant execute on function private.has_commercial_company_permission(uuid,text) to authenticated;

create or replace function public.commercial_owner_set_company_support_grant(
  p_staff_user_id uuid,
  p_organization_id uuid,
  p_permissions text[],
  p_is_active boolean default true,
  p_valid_until timestamptz default null
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_permissions text[] := coalesce(p_permissions, '{}'::text[]);
  v_allowed constant text[] := array[
    'commercial.company.read','commercial.requests.read','commercial.requests.prepare',
    'commercial.requests.approve'
  ]::text[];
  v_before jsonb;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if p_staff_user_id is null or p_organization_id is null or p_is_active is null then
    raise exception 'Staff, company and active state are required';
  end if;
  if not exists(select 1 from public.platform_admin_staff s where s.user_id=p_staff_user_id and s.is_active) then
    raise exception 'Target must be an active platform support staff member';
  end if;
  if not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='company') then
    raise exception 'Target organization must be a company account';
  end if;
  if cardinality(v_permissions) <> cardinality(array(select distinct unnest(v_permissions))) then
    raise exception 'Duplicate permissions are not allowed';
  end if;
  if not (v_permissions <@ v_allowed) then
    raise exception 'Unsupported commercial support permission';
  end if;
  if p_valid_until is not null and p_valid_until <= now() then
    raise exception 'Grant expiry must be in the future';
  end if;
  select to_jsonb(g) into v_before from public.platform_staff_commercial_grants g
   where g.staff_user_id=p_staff_user_id and g.organization_id=p_organization_id;
  insert into public.platform_staff_commercial_grants(
    staff_user_id,organization_id,permissions,is_active,valid_from,valid_until,granted_by
  ) values (
    p_staff_user_id,p_organization_id,v_permissions,p_is_active,now(),p_valid_until,auth.uid()
  )
  on conflict(staff_user_id,organization_id) do update
    set permissions=excluded.permissions,is_active=excluded.is_active,
        valid_from=now(),valid_until=excluded.valid_until,granted_by=auth.uid(),updated_at=now()
  returning id into v_id;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_support_grant_updated','commercial_company_grant',v_id,
    jsonb_build_object('staff_user_id',p_staff_user_id,'organization_id',p_organization_id,
      'before',v_before,'permissions',v_permissions,'is_active',p_is_active,'valid_until',p_valid_until));
  return v_id;
end;
$$;
revoke all on function public.commercial_owner_set_company_support_grant(uuid,uuid,text[],boolean,timestamptz) from public, anon;
grant execute on function public.commercial_owner_set_company_support_grant(uuid,uuid,text[],boolean,timestamptz) to authenticated;

create or replace function public.commercial_owner_list_company_support_grants(p_organization_id uuid default null)
returns table(
  grant_id uuid,staff_user_id uuid,staff_email text,staff_name text,organization_id uuid,
  organization_name text,permissions text[],is_active boolean,valid_from timestamptz,
  valid_until timestamptz,granted_by uuid,created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  return query
  select g.id,g.staff_user_id,u.email::text,coalesce(p.full_name,''),g.organization_id,
    o.name,g.permissions,g.is_active,g.valid_from,g.valid_until,g.granted_by,g.created_at
  from public.platform_staff_commercial_grants g
  join auth.users u on u.id=g.staff_user_id
  left join public.profiles p on p.id=g.staff_user_id
  join public.organizations o on o.id=g.organization_id
  where p_organization_id is null or g.organization_id=p_organization_id
  order by g.created_at desc;
end;
$$;
revoke all on function public.commercial_owner_list_company_support_grants(uuid) from public, anon;
grant execute on function public.commercial_owner_list_company_support_grants(uuid) to authenticated;

create or replace function public.commercial_create_company_request(
  p_organization_id uuid,
  p_request_type text,
  p_subject text,
  p_details text,
  p_requested_data jsonb default '{}'::jsonb,
  p_priority text default 'normal'
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_request_id uuid;
  v_staff uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not private.has_org_role(p_organization_id,array['owner','admin']) then
    raise exception 'Company owner/admin membership required' using errcode='42501';
  end if;
  if not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='company') then
    raise exception 'Company organization not found';
  end if;
  if p_request_type not in ('add_restaurant','add_branch','add_service','add_feature','change','technical_issue') then
    raise exception 'Invalid company request type';
  end if;
  if char_length(trim(coalesce(p_subject,''))) not between 4 and 160 then raise exception 'Subject must be 4 to 160 characters'; end if;
  if char_length(trim(coalesce(p_details,''))) not between 1 and 4000 then raise exception 'Details must be 1 to 4000 characters'; end if;
  if coalesce(p_priority,'normal') not in ('low','normal','high') then raise exception 'Invalid priority'; end if;
  insert into public.commercial_company_requests(
    organization_id,requester_user_id,request_type,subject,details,requested_data,priority
  ) values (
    p_organization_id,auth.uid(),p_request_type,trim(p_subject),trim(p_details),
    case when jsonb_typeof(coalesce(p_requested_data,'{}'::jsonb))='object' then coalesce(p_requested_data,'{}'::jsonb) else '{}'::jsonb end,
    coalesce(p_priority,'normal')
  ) returning id into v_request_id;

  insert into public.commercial_company_request_events(request_id,actor_user_id,event_type,new_status,note)
  values(v_request_id,auth.uid(),'request_submitted','submitted','تم إرسال الطلب إلى فريق معارف');
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_submitted','commercial_company_request',v_request_id,
    jsonb_build_object('organization_id',p_organization_id,'request_type',p_request_type,'priority',p_priority));
  for v_staff in
    select distinct g.staff_user_id
    from public.platform_staff_commercial_grants g
    join public.platform_admin_staff s on s.user_id=g.staff_user_id and s.is_active
    where g.organization_id=p_organization_id and g.is_active
      and g.valid_from<=now() and (g.valid_until is null or g.valid_until>now())
      and ('commercial.requests.prepare'=any(g.permissions) or 'commercial.requests.approve'=any(g.permissions))
  loop
    perform private.queue_maaref_notification(v_staff,'commercial-company-request:'||v_request_id::text||':'||v_staff::text,
      'system','طلب جديد من شركة','تم استلام طلب جديد: '||left(trim(p_subject),160),
      'commercial-requests.html',jsonb_build_object('request_id',v_request_id,'organization_id',p_organization_id));
  end loop;
  for v_staff in select a.user_id from public.platform_admins a loop
    perform private.queue_maaref_notification(v_staff,'commercial-company-owner-request:'||v_request_id::text||':'||v_staff::text,
      'system','طلب شركة جديد يحتاج متابعة','تم استلام طلب جديد: '||left(trim(p_subject),160),
      'commercial-requests.html',jsonb_build_object('request_id',v_request_id,'organization_id',p_organization_id));
  end loop;
  return v_request_id;
end;
$$;
revoke all on function public.commercial_create_company_request(uuid,text,text,text,jsonb,text) from public, anon;
grant execute on function public.commercial_create_company_request(uuid,text,text,text,jsonb,text) to authenticated;

create or replace function public.commercial_list_my_company_requests(p_organization_id uuid)
returns table(
  request_id uuid,organization_id uuid,organization_name text,request_type text,
  subject text,details text,status text,priority text,
  assigned_to uuid,review_note text,created_at timestamptz,updated_at timestamptz,completed_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not private.has_org_role(p_organization_id,array['owner','admin']) then
    raise exception 'Company owner/admin membership required' using errcode='42501';
  end if;
  return query
  select r.id,r.organization_id,o.name,r.request_type,r.subject,r.details,r.status,r.priority,
    r.assigned_to,r.review_note,r.created_at,r.updated_at,r.completed_at
  from public.commercial_company_requests r
  join public.organizations o on o.id=r.organization_id
  where r.organization_id=p_organization_id
  order by r.updated_at desc limit 100;
end;
$$;
revoke all on function public.commercial_list_my_company_requests(uuid) from public, anon;
grant execute on function public.commercial_list_my_company_requests(uuid) to authenticated;

create or replace function public.commercial_support_list_company_requests(
  p_status text default null,p_organization_id uuid default null
) returns table(
  request_id uuid,organization_id uuid,organization_name text,requester_user_id uuid,
  requester_name text,request_type text,subject text,details text,status text,priority text,
  assigned_to uuid,review_note text,created_at timestamptz,updated_at timestamptz,
  can_prepare boolean,can_approve boolean
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not private.is_platform_admin() and not exists (
    select 1 from public.platform_admin_staff s
    join public.platform_staff_commercial_grants g on g.staff_user_id=s.user_id
    where s.user_id=auth.uid() and s.is_active and g.is_active
      and g.valid_from<=now() and (g.valid_until is null or g.valid_until>now())
      and (p_organization_id is null or g.organization_id=p_organization_id)
      and g.permissions && array[
        'commercial.requests.read','commercial.requests.prepare','commercial.requests.approve'
      ]::text[]
  ) then
    raise exception 'No scoped commercial request access' using errcode='42501';
  end if;
  return query
  select r.id,r.organization_id,o.name,r.requester_user_id,coalesce(p.full_name,''),r.request_type,
    r.subject,r.details,r.status,r.priority,r.assigned_to,r.review_note,r.created_at,r.updated_at,
    (private.is_platform_admin() or private.has_commercial_company_permission(r.organization_id,'commercial.requests.prepare')),
    (private.is_platform_admin() or private.has_commercial_company_permission(r.organization_id,'commercial.requests.approve'))
  from public.commercial_company_requests r
  join public.organizations o on o.id=r.organization_id
  left join public.profiles p on p.id=r.requester_user_id
  where (p_status is null or r.status=p_status)
    and (p_organization_id is null or r.organization_id=p_organization_id)
    and (
      private.is_platform_admin()
      or private.has_commercial_company_permission(r.organization_id,'commercial.requests.read')
      or private.has_commercial_company_permission(r.organization_id,'commercial.requests.prepare')
      or private.has_commercial_company_permission(r.organization_id,'commercial.requests.approve')
    )
  order by case r.priority when 'urgent' then 0 when 'high' then 1 else 2 end,r.created_at asc
  limit 300;
end;
$$;
revoke all on function public.commercial_support_list_company_requests(text,uuid) from public, anon;
grant execute on function public.commercial_support_list_company_requests(text,uuid) to authenticated;

create or replace function public.commercial_support_claim_company_request(p_request_id uuid)
returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_request public.commercial_company_requests%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_request from public.commercial_company_requests where id=p_request_id for update;
  if not found then raise exception 'Company request not found'; end if;
  if private.is_platform_admin() then return true; end if;
  if not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare')
     and not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve') then
    raise exception 'Scoped support permission required' using errcode='42501';
  end if;
  if v_request.status in ('approved_for_activation','rejected','cancelled') then
    raise exception 'Closed company request cannot be claimed';
  end if;
  if v_request.assigned_to is not null and v_request.assigned_to<>auth.uid() then
    return false;
  end if;
  update public.commercial_company_requests set assigned_to=auth.uid(),updated_at=now() where id=p_request_id;
  insert into public.commercial_company_request_events(request_id,actor_user_id,event_type,event_data)
  values(p_request_id,auth.uid(),'request_claimed',jsonb_build_object('assigned_to',auth.uid()));
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_claimed','commercial_company_request',p_request_id,
    jsonb_build_object('organization_id',v_request.organization_id));
  return true;
end;
$$;
revoke all on function public.commercial_support_claim_company_request(uuid) from public,anon;
grant execute on function public.commercial_support_claim_company_request(uuid) to authenticated;

create or replace function public.commercial_owner_assign_company_request(
  p_request_id uuid,p_staff_user_id uuid,p_reason text default null
) returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_request public.commercial_company_requests%rowtype;v_old uuid;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  select * into v_request from public.commercial_company_requests where id=p_request_id for update;
  if not found then raise exception 'Company request not found'; end if;
  if p_staff_user_id is not null and not exists(
    select 1 from public.platform_admin_staff s
    join public.platform_staff_commercial_grants g on g.staff_user_id=s.user_id
    where s.user_id=p_staff_user_id and s.is_active and g.organization_id=v_request.organization_id
      and g.is_active and g.valid_from<=now() and (g.valid_until is null or g.valid_until>now())
      and ('commercial.requests.prepare'=any(g.permissions) or 'commercial.requests.approve'=any(g.permissions))
  ) then raise exception 'Target staff member has no active grant for this company'; end if;
  v_old:=v_request.assigned_to;
  update public.commercial_company_requests set assigned_to=p_staff_user_id,updated_at=now() where id=p_request_id;
  insert into public.commercial_company_request_events(request_id,actor_user_id,event_type,event_data,note)
  values(p_request_id,auth.uid(),'request_assigned',
    jsonb_build_object('from_user_id',v_old,'to_user_id',p_staff_user_id),left(coalesce(p_reason,''),500));
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_assigned','commercial_company_request',p_request_id,
    jsonb_build_object('organization_id',v_request.organization_id,'from_user_id',v_old,
      'to_user_id',p_staff_user_id,'reason',left(coalesce(p_reason,''),500)));
  if p_staff_user_id is not null then
    perform private.queue_maaref_notification(p_staff_user_id,
      'commercial-company-assigned:'||p_request_id::text||':'||now()::text,
      'system','تم إسناد طلب شركة إليك','تم إسناد طلب جديد أو متابعة إليك: '||left(v_request.subject,160),
      'commercial-requests.html',jsonb_build_object('request_id',p_request_id,'organization_id',v_request.organization_id));
  end if;
  return true;
end;
$$;
revoke all on function public.commercial_owner_assign_company_request(uuid,uuid,text) from public,anon;
grant execute on function public.commercial_owner_assign_company_request(uuid,uuid,text) to authenticated;

create or replace function public.commercial_support_update_company_request(
  p_request_id uuid,
  p_new_status text,
  p_note text default null
) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_request public.commercial_company_requests%rowtype;
  v_final boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_request from public.commercial_company_requests where id=p_request_id for update;
  if not found then raise exception 'Company request not found'; end if;
  if p_new_status not in ('approved','in_progress','waiting_company','ready_for_review','approved_for_activation','rejected') then
    raise exception 'Invalid status transition';
  end if;
  v_final:=p_new_status in ('approved_for_activation','rejected');
  if private.is_platform_admin() then
    null;
  elsif v_final then
    if not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve') then
      raise exception 'Owner approval or scoped approval permission required' using errcode='42501';
    end if;
    if v_request.assigned_to=auth.uid() then
      raise exception 'لا يجوز لموظف التجهيز اعتماد طلب جهزه بنفسه؛ يلزم مراجع آخر' using errcode='42501';
    end if;
  elsif not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare') then
    raise exception 'Scoped commercial request preparation permission required' using errcode='42501';
  elsif v_request.assigned_to is distinct from auth.uid() then
    raise exception 'استلم الطلب أولًا قبل تحديث حالته' using errcode='42501';
  end if;
  if v_request.status in ('approved_for_activation','rejected','cancelled') then
    raise exception 'Closed company request cannot be changed';
  end if;
  if char_length(trim(coalesce(p_note,'')))>1000 then raise exception 'Review note is too long'; end if;
  update public.commercial_company_requests
    set status=p_new_status,
        review_note=case when nullif(trim(coalesce(p_note,'')),'') is null then review_note else trim(p_note) end,
        reviewed_by=case when v_final then auth.uid() else reviewed_by end,
        assigned_to=case when assigned_to is null and not private.is_platform_admin() then auth.uid() else assigned_to end,
        updated_at=now(),
        completed_at=case when v_final then now() else completed_at end
    where id=p_request_id;
  insert into public.commercial_company_request_events(
    request_id,actor_user_id,event_type,old_status,new_status,note
  ) values (
    p_request_id,auth.uid(),'status_changed',v_request.status,p_new_status,nullif(trim(coalesce(p_note,'')),'')
  );
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_status_changed','commercial_company_request',p_request_id,
    jsonb_build_object('organization_id',v_request.organization_id,'before',v_request.status,
      'after',p_new_status,'note',left(coalesce(p_note,''),1000)));
  return true;
end;
$$;
revoke all on function public.commercial_support_update_company_request(uuid,text,text) from public, anon;
grant execute on function public.commercial_support_update_company_request(uuid,text,text) to authenticated;

create or replace function public.commercial_company_request_timeline(p_request_id uuid)
returns table(event_id uuid,event_type text,old_status text,new_status text,note text,actor_user_id uuid,created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_org uuid;
begin
  select organization_id into v_org from public.commercial_company_requests where id=p_request_id;
  if v_org is null then raise exception 'Company request not found'; end if;
  if not private.has_org_role(v_org,array['owner','admin'])
     and not private.has_commercial_company_permission(v_org,'commercial.requests.read')
     and not private.has_commercial_company_permission(v_org,'commercial.requests.prepare')
     and not private.has_commercial_company_permission(v_org,'commercial.requests.approve')
     and not private.is_platform_admin() then
    raise exception 'Not authorized to view request history' using errcode='42501';
  end if;
  return query select e.id,e.event_type,e.old_status,e.new_status,e.note,e.actor_user_id,e.created_at
    from public.commercial_company_request_events e
    where e.request_id=p_request_id order by e.created_at;
end;
$$;
revoke all on function public.commercial_company_request_timeline(uuid) from public, anon;
grant execute on function public.commercial_company_request_timeline(uuid) to authenticated;

create or replace function public.commercial_register_company_request_attachment(
  p_request_id uuid,p_object_path text,p_file_name text,p_content_type text,p_size_bytes bigint
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_request public.commercial_company_requests%rowtype;
  v_id uuid;
begin
  select * into v_request from public.commercial_company_requests where id=p_request_id;
  if not found then raise exception 'Company request not found'; end if;
  if not private.has_org_role(v_request.organization_id,array['owner','admin'])
     and not private.is_platform_admin()
     and (not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare')
       or v_request.assigned_to is distinct from auth.uid()) then
    raise exception 'Not authorized to attach files' using errcode='42501';
  end if;
  if p_object_path not like v_request.organization_id::text||'/'||p_request_id::text||'/%' then
    raise exception 'Attachment path does not match request';
  end if;
  if char_length(coalesce(p_file_name,'')) not between 1 and 180
     or p_size_bytes not between 1 and 10485760
     or p_content_type not in ('image/jpeg','image/png','image/webp','application/pdf','text/plain') then
    raise exception 'Unsupported attachment metadata';
  end if;
  if not exists(select 1 from storage.objects o where o.bucket_id='commercial-company-requests' and o.name=p_object_path) then
    raise exception 'Uploaded object not found';
  end if;
  insert into public.commercial_company_request_attachments(
    request_id,organization_id,uploaded_by,object_path,file_name,content_type,size_bytes
  ) values(p_request_id,v_request.organization_id,auth.uid(),p_object_path,p_file_name,p_content_type,p_size_bytes)
  returning id into v_id;
  insert into public.commercial_company_request_events(request_id,actor_user_id,event_type,event_data)
  values(p_request_id,auth.uid(),'attachment_added',jsonb_build_object('file_name',p_file_name,'size_bytes',p_size_bytes));
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_attachment_added','commercial_company_request',p_request_id,
    jsonb_build_object('organization_id',v_request.organization_id,'attachment_id',v_id,
      'file_name',p_file_name,'content_type',p_content_type,'size_bytes',p_size_bytes));
  return v_id;
end;
$$;
revoke all on function public.commercial_register_company_request_attachment(uuid,text,text,text,bigint) from public, anon;
grant execute on function public.commercial_register_company_request_attachment(uuid,text,text,text,bigint) to authenticated;

create or replace function public.commercial_list_company_request_attachments(p_request_id uuid)
returns table(attachment_id uuid,file_name text,content_type text,size_bytes bigint,object_path text,created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_org uuid;
begin
  select organization_id into v_org from public.commercial_company_requests where id=p_request_id;
  if v_org is null then raise exception 'Company request not found'; end if;
  if not private.has_org_role(v_org,array['owner','admin'])
     and not private.has_commercial_company_permission(v_org,'commercial.requests.read')
     and not private.has_commercial_company_permission(v_org,'commercial.requests.prepare')
     and not private.has_commercial_company_permission(v_org,'commercial.requests.approve')
     and not private.is_platform_admin() then
    raise exception 'Not authorized to view attachments' using errcode='42501';
  end if;
  return query select a.id,a.file_name,a.content_type,a.size_bytes,a.object_path,a.created_at
    from public.commercial_company_request_attachments a
    where a.request_id=p_request_id order by a.created_at;
end;
$$;
revoke all on function public.commercial_list_company_request_attachments(uuid) from public, anon;
grant execute on function public.commercial_list_company_request_attachments(uuid) to authenticated;

-- Private attachments: only the owning company and explicitly scoped support staff can upload/read.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('commercial-company-requests','commercial-company-requests',false,10485760,
  array['image/jpeg','image/png','image/webp','application/pdf','text/plain'])
on conflict(id) do update set public=false,file_size_limit=10485760,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists commercial_company_request_files_upload on storage.objects;
create policy commercial_company_request_files_upload on storage.objects
for insert to authenticated
with check (
  bucket_id='commercial-company-requests'
  and exists (
    select 1 from public.commercial_company_requests r
    where r.id::text=(storage.foldername(name))[2]
      and r.organization_id::text=(storage.foldername(name))[1]
      and (
        private.has_org_role(r.organization_id,array['owner','admin'])
        or private.is_platform_admin()
        or (private.has_commercial_company_permission(r.organization_id,'commercial.requests.prepare')
          and r.assigned_to=auth.uid())
      )
  )
);
drop policy if exists commercial_company_request_files_read on storage.objects;
create policy commercial_company_request_files_read on storage.objects
for select to authenticated
using (
  bucket_id='commercial-company-requests'
  and exists (
    select 1 from public.commercial_company_requests r
    where r.id::text=(storage.foldername(name))[2]
      and r.organization_id::text=(storage.foldername(name))[1]
      and (
        private.has_org_role(r.organization_id,array['owner','admin'])
        or private.has_commercial_company_permission(r.organization_id,'commercial.requests.read')
        or private.has_commercial_company_permission(r.organization_id,'commercial.requests.prepare')
        or private.has_commercial_company_permission(r.organization_id,'commercial.requests.approve')
        or private.is_platform_admin()
      )
  )
);

create or replace function private.notify_commercial_company_request_status()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if new.status is distinct from old.status then
    perform private.queue_maaref_notification(
      new.requester_user_id,
      'commercial-company-request:'||new.id::text||':'||new.status,
      'system',
      case new.status
        when 'approved' then 'تمت الموافقة على طلب شركتك'
        when 'in_progress' then 'بدأ فريق معارف تنفيذ طلب شركتك'
        when 'waiting_company' then 'نحتاج معلومات إضافية من شركتك'
        when 'ready_for_review' then 'طلب شركتك جاهز للمراجعة'
        when 'approved_for_activation' then 'تم اعتماد تفعيل الإضافة'
        when 'rejected' then 'تم رفض طلب شركتك'
        else 'تم تحديث طلب شركتك'
      end,
      left(new.subject||' · '||coalesce(new.review_note,'افتح طلباتك لمعرفة التفاصيل.'),220),
      'commercial-requests.html',
      jsonb_build_object('request_id',new.id,'organization_id',new.organization_id,'status',new.status)
    );
  end if;
  return new;
end;
$$;
revoke all on function private.notify_commercial_company_request_status() from public, anon, authenticated;
drop trigger if exists commercial_company_request_status_notification on public.commercial_company_requests;
create trigger commercial_company_request_status_notification
after update of status on public.commercial_company_requests
for each row execute function private.notify_commercial_company_request_status();


create or replace function public.commercial_company_request_messages(p_request_id uuid)
returns table(message_id uuid,sender_user_id uuid,sender_role text,body text,is_internal boolean,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare
  v_request public.commercial_company_requests%rowtype;
  v_company_member boolean;
  v_support_access boolean;
begin
  select * into v_request from public.commercial_company_requests where id=p_request_id;
  if not found then raise exception 'Company request not found'; end if;
  v_company_member:=private.has_org_role(v_request.organization_id,array['owner','admin']);
  v_support_access:=private.is_platform_admin()
    or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.read')
    or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare')
    or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve');
  if not v_company_member and not v_support_access then
    raise exception 'Not authorized to view company request messages' using errcode='42501';
  end if;
  return query
    select m.id,m.sender_user_id,m.sender_role,m.body,m.is_internal,m.created_at
    from public.commercial_company_request_messages m
    where m.request_id=v_request.id
      and (not m.is_internal or ((private.is_platform_admin() or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare') or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve')) and not v_company_member))
    order by m.created_at;
end;
$$;
revoke all on function public.commercial_company_request_messages(uuid) from public,anon;
grant execute on function public.commercial_company_request_messages(uuid) to authenticated;

create or replace function public.commercial_company_request_reply(
  p_request_id uuid,p_body text,p_is_internal boolean default false
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_request public.commercial_company_requests%rowtype;
  v_company_member boolean;
  v_support_access boolean;
  v_role text;
  v_message_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if char_length(trim(coalesce(p_body,''))) not between 1 and 4000 then
    raise exception 'Message must be 1 to 4000 characters';
  end if;
  select * into v_request from public.commercial_company_requests where id=p_request_id for update;
  if not found then raise exception 'Company request not found'; end if;
  v_company_member:=private.has_org_role(v_request.organization_id,array['owner','admin']);
  v_support_access:=private.is_platform_admin()
    or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare')
    or private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve');
  if v_company_member then
    if p_is_internal then raise exception 'Company members cannot send internal notes'; end if;
    if v_request.status in ('approved_for_activation','rejected','cancelled') then
      raise exception 'This company request is closed';
    end if;
    v_role:='requester';
  elsif v_support_access then
    if not private.is_platform_admin()
       and private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.prepare')
       and not private.has_commercial_company_permission(v_request.organization_id,'commercial.requests.approve')
       and v_request.assigned_to is distinct from auth.uid() then
      raise exception 'استلم الطلب أولًا قبل الرد' using errcode='42501';
    end if;
    v_role:=case when private.is_platform_admin() then 'supervisor' else 'agent' end;
  else
    raise exception 'Not authorized to reply to this company request' using errcode='42501';
  end if;

  insert into public.commercial_company_request_messages(request_id,sender_user_id,sender_role,body,is_internal)
  values(v_request.id,auth.uid(),v_role,trim(p_body),coalesce(p_is_internal,false))
  returning id into v_message_id;

  insert into public.commercial_company_request_events(request_id,actor_user_id,event_type,event_data)
  values(v_request.id,auth.uid(),'message_sent',
    jsonb_build_object('message_id',v_message_id,'sender_role',v_role,'is_internal',coalesce(p_is_internal,false)));
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'commercial_company_request_message_sent','commercial_company_request',v_request.id,
    jsonb_build_object('organization_id',v_request.organization_id,'message_id',v_message_id,
      'sender_role',v_role,'is_internal',coalesce(p_is_internal,false)));

  if v_role in ('agent','supervisor') and not coalesce(p_is_internal,false) then
    perform private.queue_maaref_notification(v_request.requester_user_id,
      'commercial-company-reply:'||v_message_id::text,'system','رد جديد من دعم معارف',
      left(trim(p_body),180),'commercial-requests.html',
      jsonb_build_object('request_id',v_request.id,'organization_id',v_request.organization_id));
  elsif v_role='requester' and v_request.assigned_to is not null then
    perform private.queue_maaref_notification(
      v_request.assigned_to,
      'commercial-company-customer-reply:'||v_message_id::text,'system','رد جديد من الشركة',
      left(trim(p_body),180),'commercial-requests.html',
      jsonb_build_object('request_id',v_request.id,'organization_id',v_request.organization_id));
  elsif v_role='requester' then
    perform private.queue_maaref_notification(
      (select a.user_id from public.platform_admins a order by a.granted_at limit 1),
      'commercial-company-customer-reply:'||v_message_id::text,'system','رد جديد من الشركة',
      left(trim(p_body),180),'commercial-requests.html',
      jsonb_build_object('request_id',v_request.id,'organization_id',v_request.organization_id));
  end if;
  return v_message_id;
end;
$$;
revoke all on function public.commercial_company_request_reply(uuid,text,boolean) from public,anon;
grant execute on function public.commercial_company_request_reply(uuid,text,boolean) to authenticated;


create or replace function public.commercial_company_request_permissions(p_request_id uuid)
returns table(can_reply boolean,can_send_internal boolean,can_attach boolean)
language plpgsql stable security definer set search_path=''
as $$
declare v_org uuid;v_member boolean;v_prepare boolean;v_approve boolean;v_assigned uuid;
begin
  select organization_id,assigned_to into v_org,v_assigned from public.commercial_company_requests where id=p_request_id;
  if v_org is null then raise exception 'Company request not found'; end if;
  v_member:=private.has_org_role(v_org,array['owner','admin']);
  v_prepare:=private.is_platform_admin() or private.has_commercial_company_permission(v_org,'commercial.requests.prepare');
  v_approve:=private.is_platform_admin() or private.has_commercial_company_permission(v_org,'commercial.requests.approve');
  if not v_member and not v_prepare and not v_approve
     and not private.has_commercial_company_permission(v_org,'commercial.requests.read') then
    raise exception 'Not authorized to inspect request permissions' using errcode='42501';
  end if;
  return query select
    (v_member or v_approve or (v_prepare and v_assigned=auth.uid())),
    (not v_member and (v_approve or (v_prepare and v_assigned=auth.uid()))),
    (v_member or private.is_platform_admin() or (v_prepare and v_assigned=auth.uid()));
end;
$$;
revoke all on function public.commercial_company_request_permissions(uuid) from public,anon;
grant execute on function public.commercial_company_request_permissions(uuid) to authenticated;


create or replace function public.commercial_owner_list_company_request_audit(
  p_organization_id uuid default null,p_limit integer default 100
) returns table(
  audit_id uuid,actor_user_id uuid,actor_name text,action text,entity_type text,
  entity_id uuid,organization_id uuid,organization_name text,details jsonb,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  return query
  select a.id,a.actor_user_id,coalesce(p.full_name,''),a.action,a.entity_type,a.entity_id,
    nullif(a.details->>'organization_id','')::uuid,o.name,a.details,a.created_at
  from public.platform_admin_audit_log a
  left join public.profiles p on p.id=a.actor_user_id
  left join public.organizations o on o.id=nullif(a.details->>'organization_id','')::uuid
  where a.entity_type in ('commercial_company_request','commercial_company_grant')
    and (p_organization_id is null or nullif(a.details->>'organization_id','')::uuid=p_organization_id)
  order by a.created_at desc
  limit greatest(1,least(coalesce(p_limit,100),300));
end;
$$;
revoke all on function public.commercial_owner_list_company_request_audit(uuid,integer) from public,anon;
grant execute on function public.commercial_owner_list_company_request_audit(uuid,integer) to authenticated;
