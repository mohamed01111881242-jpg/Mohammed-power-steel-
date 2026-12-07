-- PROPOSAL ONLY — do not execute against production until migration history drift is reconciled.
-- Adds a lease timestamp so a scheduled dispatcher can safely recover jobs
-- abandoned in "processing" after a function crash or runtime termination.

alter table public.maaref_notification_jobs
  add column if not exists claimed_at timestamptz;

-- Backfill existing processing rows conservatively. Their creation time is
-- used only as a recovery baseline; the dispatcher waits for its lease window.
update public.maaref_notification_jobs
set claimed_at = coalesce(claimed_at, created_at)
where status = 'processing'
  and claimed_at is null;

create index if not exists maaref_notification_jobs_processing_lease_idx
  on public.maaref_notification_jobs (claimed_at)
  where status = 'processing';

comment on column public.maaref_notification_jobs.claimed_at is
  'Lease start time for a processing notification job; stale leases may be reclaimed by the dispatcher.';
