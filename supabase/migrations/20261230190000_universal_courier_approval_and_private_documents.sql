-- Universal Maaref approval gate for delivery-company couriers and private
-- application-document storage. Independent couriers retain their existing
-- platform_courier_profiles approval workflow.
begin;

alter table public.memberships
  add column if not exists courier_platform_approval_status text not null default 'pending',
  add column if not exists courier_platform_reviewed_by uuid,
  add column if not exists courier_platform_reviewed_at timestamptz,
  add column if not exists courier_platform_review_note text not null default '';

alter table public.memberships
  drop constraint if exists memberships_courier_platform_approval_status_check;
alter table public.memberships
  add constraint memberships_courier_platform_approval_status_check
  check (courier_platform_approval_status in ('pending','approved','rejected','suspended'));

-- Existing company couriers must also pass the platform review; do not
-- grandfather existing memberships into operational access.
update public.memberships m
set courier_platform_approval_status = 'pending',
    courier_platform_reviewed_by = null,
    courier_platform_reviewed_at = null,
    courier_platform_review_note = ''
from public.organizations o
where o.id = m.organization_id
  and o.account_type = 'delivery_company'
  and m.member_role = 'staff';

-- Re-review the existing independent fleet as well: old approval is not a
-- substitute for the newly required document set. Disable availability until
-- documents are submitted and an administrator approves again.
update public.platform_courier_profiles
set approval_status = 'pending',
    reviewed_by = null,
    reviewed_at = null,
    review_note = 'إعادة مراجعة مطلوبة بعد اعتماد سياسة مستندات المندوبين',
    updated_at = now()
where approval_status = 'approved';

update public.platform_courier_presence pr
set is_available = false, updated_at = now()
where pr.user_id in (
  select p.user_id from public.platform_courier_profiles p
  where p.approval_status = 'pending'
);

-- Company couriers who were previously online are also set offline pending
-- platform review, so dispatch never selects an unapproved courier.
update public.delivery_courier_presence pr
set is_available = false, updated_at = now()
from public.memberships m
join public.organizations o on o.id = m.organization_id
where pr.organization_id = m.organization_id
  and pr.user_id = m.user_id
  and o.account_type = 'delivery_company'
  and m.member_role = 'staff';

create table if not exists public.courier_application_documents (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null,
  organization_id uuid,
  document_type text not null check (document_type in
    ('identity_front','identity_back','driving_license','vehicle_registration','vehicle_photo','other')),
  object_path text not null unique,
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp','application/pdf')),
  file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 10485760),
  created_at timestamptz not null default now(),
  constraint courier_application_documents_path_owner_check
    check (split_part(object_path,'/',1) = courier_user_id::text)
);

create index if not exists courier_application_documents_user_created_idx
  on public.courier_application_documents(courier_user_id, created_at desc);
create index if not exists courier_application_documents_org_idx
  on public.courier_application_documents(organization_id, created_at desc);

alter table public.courier_application_documents enable row level security;
revoke all on public.courier_application_documents from anon, authenticated;
grant select, insert on public.courier_application_documents to authenticated;

drop policy if exists courier_application_documents_owner_read on public.courier_application_documents;
create policy courier_application_documents_owner_read
on public.courier_application_documents for select to authenticated
using (
  courier_user_id = (select auth.uid())
  and (
    exists (select 1 from public.platform_courier_profiles p where p.user_id = (select auth.uid()))
    or exists (
      select 1 from public.memberships m
      join public.organizations o on o.id = m.organization_id
      where m.user_id = (select auth.uid()) and o.account_type = 'delivery_company'
    )
  )
);

drop policy if exists courier_application_documents_owner_insert on public.courier_application_documents;
create policy courier_application_documents_owner_insert
on public.courier_application_documents for insert to authenticated
with check (
  courier_user_id = (select auth.uid())
  and (
    (organization_id is null and exists (
      select 1 from public.platform_courier_profiles p where p.user_id = (select auth.uid())
    ))
    or exists (
      select 1 from public.memberships m
      join public.organizations o on o.id = m.organization_id
      where m.user_id = (select auth.uid())
        and m.organization_id = courier_application_documents.organization_id
        and o.account_type = 'delivery_company'
    )
  )
);

create or replace function public.verify_courier_application_document_object()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'courier-application-documents'
      and o.name = new.object_path
  ) then
    raise exception 'لا يمكن تسجيل مستند قبل اكتمال رفع الملف إلى التخزين الخاص'
      using errcode = '23503';
  end if;
  return new;
end;
$function$;

drop trigger if exists courier_application_document_object_exists
  on public.courier_application_documents;
create trigger courier_application_document_object_exists
before insert on public.courier_application_documents
for each row execute function public.verify_courier_application_document_object();

-- A private bucket. Each user may write only beneath their own UUID folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'courier-application-documents',
  'courier-application-documents',
  false,
  10485760,
  array['image/jpeg','image/png','image/webp','application/pdf']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists courier_application_documents_storage_insert on storage.objects;
create policy courier_application_documents_storage_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'courier-application-documents'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and (
    exists (select 1 from public.platform_courier_profiles p where p.user_id = (select auth.uid()))
    or exists (
      select 1 from public.memberships m
      join public.organizations o on o.id = m.organization_id
      where m.user_id = (select auth.uid()) and o.account_type = 'delivery_company'
    )
  )
);

drop policy if exists courier_application_documents_storage_read on storage.objects;
create policy courier_application_documents_storage_read
on storage.objects for select to authenticated
using (
  bucket_id = 'courier-application-documents'
  and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or public.admin_check_platform_permission('couriers.read')
  )
);

drop policy if exists courier_application_documents_storage_delete on storage.objects;
create policy courier_application_documents_storage_delete
on storage.objects for delete to authenticated
using (
  bucket_id = 'courier-application-documents'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and not exists (
    select 1 from public.courier_application_documents d
    where d.object_path = storage.objects.name
  )
);

create or replace function public.enforce_delivery_company_courier_platform_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_account_type text;
  v_approval text;
begin
  if tg_table_name = 'delivery_courier_presence' then
    select o.account_type, m.courier_platform_approval_status
      into v_account_type, v_approval
    from public.memberships m
    join public.organizations o on o.id = m.organization_id
    where m.user_id = new.user_id
      and m.organization_id = new.organization_id
      and m.member_role = 'staff'
    limit 1;

    if v_account_type = 'delivery_company' and v_approval is distinct from 'approved' then
      if new.is_available then
        raise exception 'مندوب شركة التوصيل يحتاج اعتماد إدارة معارف قبل تفعيل التوفر'
          using errcode = '42501';
      end if;
    end if;
    return new;
  end if;

  select o.account_type, m.courier_platform_approval_status
    into v_account_type, v_approval
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  where m.user_id = new.courier_user_id
    and o.account_type = 'delivery_company'
    and m.member_role = 'staff'
  order by case m.courier_platform_approval_status when 'approved' then 0 else 1 end
  limit 1;

  if v_account_type = 'delivery_company'
     and v_approval is distinct from 'approved'
     and new.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    raise exception 'مندوب شركة التوصيل لا يمكنه استقبال أو تنفيذ المهام قبل اعتماد إدارة معارف'
      using errcode = '42501';
  end if;
  return new;
end;
$function$;

drop trigger if exists delivery_company_courier_platform_approval_presence
  on public.delivery_courier_presence;
create trigger delivery_company_courier_platform_approval_presence
before insert or update of is_available on public.delivery_courier_presence
for each row execute function public.enforce_delivery_company_courier_platform_approval();

drop trigger if exists delivery_company_courier_platform_approval_assignment
  on public.delivery_courier_assignments;
create trigger delivery_company_courier_platform_approval_assignment
before insert or update of status on public.delivery_courier_assignments
for each row execute function public.enforce_delivery_company_courier_platform_approval();

create or replace function public.require_courier_application_documents_before_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid;
  v_org_id uuid;
  v_required_count integer;
begin
  if tg_table_name = 'platform_courier_profiles' then
    if new.approval_status = 'approved' and old.approval_status is distinct from 'approved' then
      v_user_id := new.user_id;
      v_org_id := null;
    end if;
  elsif tg_table_name = 'memberships' then
    if new.courier_platform_approval_status = 'approved'
       and old.courier_platform_approval_status is distinct from 'approved' then
      if exists (select 1 from public.organizations o
        where o.id = new.organization_id and o.account_type = 'delivery_company') then
        v_user_id := new.user_id;
        v_org_id := new.organization_id;
      end if;
    end if;
  end if;

  if v_user_id is not null then
    select count(distinct d.document_type)::integer into v_required_count
    from public.courier_application_documents d
    where d.courier_user_id = v_user_id
      and d.organization_id is not distinct from v_org_id
      and d.document_type in ('identity_front','driving_license','vehicle_registration');
    if v_required_count < 3 then
      raise exception 'لا يمكن اعتماد المندوب قبل رفع صورة الهوية ورخصة القيادة ومستند المركبة'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists platform_courier_documents_required_for_approval
  on public.platform_courier_profiles;
create trigger platform_courier_documents_required_for_approval
before update of approval_status on public.platform_courier_profiles
for each row execute function public.require_courier_application_documents_before_approval();

drop trigger if exists company_courier_documents_required_for_approval
  on public.memberships;
create trigger company_courier_documents_required_for_approval
before update of courier_platform_approval_status on public.memberships
for each row execute function public.require_courier_application_documents_before_approval();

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
    raise exception 'Platform admin access required' using errcode = '42501';
  end if;
  return query
  select m.organization_id, o.name, m.user_id,
    coalesce(p.full_name, u.email, 'مندوب شركة'),
    u.email::text, coalesce(p.phone, ''),
    m.member_role, m.courier_platform_approval_status,
    m.created_at, m.courier_platform_reviewed_at, m.courier_platform_review_note
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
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
begin
  if not public.admin_check_platform_permission('couriers.manage') then
    raise exception 'Platform admin access required' using errcode = '42501';
  end if;
  if p_decision not in ('approved','rejected','suspended') then
    raise exception 'Invalid courier approval decision' using errcode = '22023';
  end if;

  update public.memberships m
  set courier_platform_approval_status = p_decision,
      courier_platform_reviewed_by = (select auth.uid()),
      courier_platform_reviewed_at = now(),
      courier_platform_review_note = coalesce(p_note,'')
  from public.organizations o
  where m.organization_id = p_organization_id
    and m.user_id = p_user_id
    and m.organization_id = o.id
    and o.account_type = 'delivery_company'
    and m.member_role = 'staff';

  if not found then
    raise exception 'Company courier membership not found' using errcode = 'P0002';
  end if;

  if p_decision <> 'approved' then
    update public.delivery_courier_presence
    set is_available = false, updated_at = now()
    where organization_id = p_organization_id and user_id = p_user_id;
  end if;

  return jsonb_build_object('status',p_decision,'organization_id',p_organization_id,'user_id',p_user_id);
end;
$function$;

create or replace function public.admin_list_courier_application_documents(p_user_id uuid)
returns table (
  id uuid,
  courier_user_id uuid,
  organization_id uuid,
  document_type text,
  object_path text,
  mime_type text,
  file_size_bytes bigint,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not public.admin_check_platform_permission('couriers.read') then
    raise exception 'Platform admin access required' using errcode = '42501';
  end if;
  return query
  select d.id,d.courier_user_id,d.organization_id,d.document_type,d.object_path,
    d.mime_type,d.file_size_bytes,d.created_at
  from public.courier_application_documents d
  where d.courier_user_id = p_user_id
  order by d.created_at desc;
end;
$function$;

revoke all on function public.admin_list_pending_company_courier_approvals() from public, anon;
revoke all on function public.admin_review_company_courier_approval(uuid,uuid,text,text) from public, anon;
revoke all on function public.admin_list_courier_application_documents(uuid) from public, anon;
grant execute on function public.admin_list_pending_company_courier_approvals() to authenticated;
grant execute on function public.admin_review_company_courier_approval(uuid,uuid,text,text) to authenticated;
grant execute on function public.admin_list_courier_application_documents(uuid) to authenticated;

commit;
