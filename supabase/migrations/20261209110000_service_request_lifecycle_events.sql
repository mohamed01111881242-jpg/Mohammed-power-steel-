-- Additive foundation for a cross-sector, auditable order lifecycle.
-- This file is committed to the feature branch only; it is NOT applied to production.
-- Keep customer/provider access scoped to organizations participating in each request.

create table if not exists public.service_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in ('request_created','request_status_changed')),
  from_status text,
  to_status text,
  event_details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  check (
    (event_type = 'request_created' and from_status is null and to_status is not null)
    or
    (event_type = 'request_status_changed' and from_status is not null and to_status is not null and from_status <> to_status)
  )
);

create index if not exists service_request_events_request_timeline_idx
  on public.service_request_events(request_id, created_at desc, id desc);

alter table public.service_request_events enable row level security;
revoke all on public.service_request_events from public, anon, authenticated;
grant select on public.service_request_events to authenticated;

drop policy if exists service_request_events_participant_read on public.service_request_events;
create policy service_request_events_participant_read
  on public.service_request_events
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.service_requests r
      where r.id = service_request_events.request_id
        and private.is_org_member(r.organization_id)
    )
    or exists (
      select 1
      from public.offers o
      where o.request_id = service_request_events.request_id
        and private.is_org_member(o.provider_organization_id)
    )
  );

create or replace function private.capture_service_request_lifecycle_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.service_request_events(
      request_id, actor_user_id, event_type, from_status, to_status, event_details
    ) values (
      new.id,
      (select auth.uid()),
      'request_created',
      null,
      new.status,
      jsonb_build_object('title', new.title, 'request_type', new.request_type)
    );
    return new;
  end if;

  if new.status is distinct from old.status then
    insert into public.service_request_events(
      request_id, actor_user_id, event_type, from_status, to_status, event_details
    ) values (
      new.id,
      (select auth.uid()),
      'request_status_changed',
      old.status,
      new.status,
      jsonb_build_object('title', new.title, 'request_type', new.request_type)
    );
  end if;

  return new;
end;
$$;

revoke all on function private.capture_service_request_lifecycle_event() from public, anon, authenticated;

drop trigger if exists maaref_capture_service_request_created on public.service_requests;
create trigger maaref_capture_service_request_created
  after insert on public.service_requests
  for each row execute function private.capture_service_request_lifecycle_event();

drop trigger if exists maaref_capture_service_request_status on public.service_requests;
create trigger maaref_capture_service_request_status
  after update of status on public.service_requests
  for each row
  when (old.status is distinct from new.status)
  execute function private.capture_service_request_lifecycle_event();

comment on table public.service_request_events is
  'Append-only lifecycle timeline for customer service requests; readable only by participating organizations.';


do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'service_request_events'
  ) then
    alter publication supabase_realtime add table public.service_request_events;
  end if;
end
$$;
