-- Reconstruct the live production work-log table that was provisioned outside
-- the recorded migration ledger. Catalog-verified columns, constraints, indexes,
-- RLS policy and grants are reproduced here so a clean replay has the same object.
-- This is a forward schema restoration, not a placeholder or a no-op.

begin;

create table if not exists public.maaref_temp_courier_work_logs (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.maaref_temp_courier_bookings(id) on delete cascade,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  entry_type text not null default 'task'
    check (entry_type = any (array['task','delivery','break','incident','note']::text[])),
  description text not null
    check (length(trim(description)) >= 2 and length(trim(description)) <= 1200),
  proof_url text
    check (proof_url is null or proof_url ~ '^https://'),
  created_at timestamptz not null default now()
);

create index if not exists maaref_temp_work_logs_booking_created_idx
  on public.maaref_temp_courier_work_logs (booking_id, created_at desc);

alter table public.maaref_temp_courier_work_logs enable row level security;

drop policy if exists maaref_temp_work_log_participant_read
  on public.maaref_temp_courier_work_logs;

create policy maaref_temp_work_log_participant_read
  on public.maaref_temp_courier_work_logs
  for select to authenticated
  using (
    exists (
      select 1
      from public.maaref_temp_courier_bookings b
      where b.id = maaref_temp_courier_work_logs.booking_id
        and (
          b.requester_user_id = auth.uid()
          or b.selected_courier_user_id = auth.uid()
          or exists (
            select 1
            from public.memberships m
            where m.organization_id = b.requester_organization_id
              and m.user_id = auth.uid()
              and m.member_role in ('owner','admin','manager')
          )
        )
    )
  );

revoke all on table public.maaref_temp_courier_work_logs from public, anon, authenticated;
grant select on table public.maaref_temp_courier_work_logs to authenticated;
grant all on table public.maaref_temp_courier_work_logs to service_role;

commit;
