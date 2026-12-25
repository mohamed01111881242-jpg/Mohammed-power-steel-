create table if not exists public.service_request_timeline (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  event_type text not null,
  old_status text,
  new_status text,
  actor_user_id uuid,
  event_details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists service_request_timeline_request_created_idx
  on public.service_request_timeline(request_id, created_at desc);
alter table public.service_request_timeline enable row level security;
drop policy if exists service_request_timeline_select_parties on public.service_request_timeline;
create policy service_request_timeline_select_parties
on public.service_request_timeline for select to authenticated
using (
  private.is_platform_admin()
  or exists (
    select 1 from public.service_requests r
    join public.memberships m on m.organization_id = r.organization_id
    where r.id = service_request_timeline.request_id and m.user_id = (select auth.uid())
  )
  or exists (
    select 1 from public.offers o
    join public.memberships m on m.organization_id = o.provider_organization_id
    where o.request_id = service_request_timeline.request_id and m.user_id = (select auth.uid())
  )
);
revoke all on public.service_request_timeline from anon, public;
grant select on public.service_request_timeline to authenticated;
create or replace function public.capture_service_request_timeline()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid;
begin
  v_actor := auth.uid();
  if tg_op = 'INSERT' then
    insert into public.service_request_timeline
      (request_id,event_type,new_status,actor_user_id,event_details,created_at)
    values
      (new.id,'request_created',new.status,coalesce(v_actor,new.created_by),
       jsonb_build_object('request_type',new.request_type,'title',new.title,'city',new.city),
       coalesce(new.created_at,now()));
    return new;
  end if;
  if new.status is distinct from old.status then
    insert into public.service_request_timeline
      (request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values
      (new.id,'status_changed',old.status,new.status,v_actor,
       jsonb_build_object('request_type',new.request_type,'title',new.title));
  end if;
  return new;
end;
$$;
drop trigger if exists service_request_timeline_capture on public.service_requests;
create trigger service_request_timeline_capture
after insert or update of status on public.service_requests
for each row execute function public.capture_service_request_timeline();