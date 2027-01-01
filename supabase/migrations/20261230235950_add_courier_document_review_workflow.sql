-- Document-level review state and immutable reviewer audit.
begin;

alter table public.courier_application_documents
  add column if not exists review_status text not null default 'pending',
  add column if not exists reviewed_by uuid,
  add column if not exists reviewed_at timestamptz,
  add column if not exists review_note text not null default '';

alter table public.courier_application_documents
  drop constraint if exists courier_application_documents_review_status_check;
alter table public.courier_application_documents
  add constraint courier_application_documents_review_status_check
  check (review_status in ('pending','approved','rejected'));

create table if not exists public.courier_application_document_review_events (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.courier_application_documents(id),
  courier_user_id uuid not null references auth.users(id),
  organization_id uuid,
  actor_user_id uuid not null references auth.users(id),
  decision text not null check (decision in ('approved','rejected')),
  note text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists courier_document_review_events_courier_idx
  on public.courier_application_document_review_events(courier_user_id,created_at desc);

alter table public.courier_application_document_review_events enable row level security;
revoke all on public.courier_application_document_review_events from public,anon,authenticated;

create or replace function public.prevent_courier_document_review_event_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception 'Courier document review audit events are append-only'
    using errcode='42501';
end;
$function$;

drop trigger if exists courier_document_review_events_append_only
  on public.courier_application_document_review_events;
create trigger courier_document_review_events_append_only
before update or delete on public.courier_application_document_review_events
for each row execute function public.prevent_courier_document_review_event_mutation();

revoke all on function public.prevent_courier_document_review_event_mutation() from public,anon,authenticated;

create or replace function public.admin_review_courier_application_document(
  p_document_id uuid,
  p_decision text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_doc public.courier_application_documents%rowtype;
begin
  if not public.admin_check_platform_permission('couriers.manage') then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'Invalid document review decision' using errcode='22023';
  end if;

  select * into v_doc
  from public.courier_application_documents
  where id=p_document_id
  for update;
  if not found then
    raise exception 'Courier application document not found' using errcode='P0002';
  end if;

  update public.courier_application_documents
  set review_status=p_decision,
      reviewed_by=(select auth.uid()),
      reviewed_at=now(),
      review_note=coalesce(p_note,'')
  where id=p_document_id;

  insert into public.courier_application_document_review_events(
    document_id,courier_user_id,organization_id,actor_user_id,decision,note
  ) values (
    v_doc.id,v_doc.courier_user_id,v_doc.organization_id,(select auth.uid()),
    p_decision,coalesce(p_note,'')
  );

  return jsonb_build_object('document_id',p_document_id,'status',p_decision);
end;
$function$;

revoke all on function public.admin_review_courier_application_document(uuid,text,text) from public,anon;
grant execute on function public.admin_review_courier_application_document(uuid,text,text) to authenticated;

-- Approval is allowed only after the required documents have themselves
-- passed an explicit platform review (not merely been uploaded).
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
      and d.document_type in ('identity_front','driving_license','vehicle_registration')
      and d.review_status='approved'
      and d.reviewed_by is not null
      and d.reviewed_at is not null;
    if v_required_count < 3 then
      raise exception 'لا يمكن اعتماد المندوب قبل مراجعة واعتماد الهوية ورخصة القيادة ومستند المركبة'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$;

revoke all on function public.require_courier_application_documents_before_approval() from public,anon,authenticated;

drop function if exists public.admin_list_courier_application_documents(uuid);
create function public.admin_list_courier_application_documents(p_user_id uuid)
returns table (
  id uuid,
  courier_user_id uuid,
  organization_id uuid,
  document_type text,
  object_path text,
  mime_type text,
  file_size_bytes bigint,
  created_at timestamptz,
  review_status text,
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
  select d.id,d.courier_user_id,d.organization_id,d.document_type,d.object_path,
    d.mime_type,d.file_size_bytes,d.created_at,d.review_status,d.reviewed_at,d.review_note
  from public.courier_application_documents d
  where d.courier_user_id = p_user_id
  order by d.created_at desc;
end;
$function$;

revoke all on function public.admin_list_courier_application_documents(uuid) from public,anon;
grant execute on function public.admin_list_courier_application_documents(uuid) to authenticated;

commit;
