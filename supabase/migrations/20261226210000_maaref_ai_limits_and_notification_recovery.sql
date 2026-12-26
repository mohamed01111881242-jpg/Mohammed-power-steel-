-- Production-readiness controls for Maaref AI cost limits and notification recovery.
-- Source migration only: do not apply to a persistent Supabase environment without approval.

create table if not exists private.maaref_ai_rate_limits (
  user_id uuid not null,
  action_key text not null check (action_key in ('platform-assistant','ai-negotiator')),
  window_started_at timestamptz not null,
  request_count integer not null check (request_count > 0),
  updated_at timestamptz not null default now(),
  primary key (user_id, action_key)
);

alter table private.maaref_ai_rate_limits enable row level security;
revoke all on private.maaref_ai_rate_limits from public, anon, authenticated;
grant all on private.maaref_ai_rate_limits to service_role;

create or replace function public.consume_maaref_ai_rate_limit(
  p_user_id uuid,
  p_action text,
  p_limit integer,
  p_window_seconds integer
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
  v_now timestamptz := clock_timestamp();
begin
  if p_user_id is null
     or p_action is null
     or p_limit is null
     or p_window_seconds is null
     or p_action not in ('platform-assistant','ai-negotiator')
     or p_limit < 1 or p_limit > 120
     or p_window_seconds < 10 or p_window_seconds > 3600 then
    raise exception 'Invalid AI rate-limit parameters' using errcode = '22023';
  end if;

  insert into private.maaref_ai_rate_limits(user_id, action_key, window_started_at, request_count, updated_at)
  values (p_user_id, p_action, v_now, 1, v_now)
  on conflict (user_id, action_key) do update
    set window_started_at = case
          when private.maaref_ai_rate_limits.window_started_at <= v_now - make_interval(secs => p_window_seconds)
          then v_now else private.maaref_ai_rate_limits.window_started_at end,
        request_count = case
          when private.maaref_ai_rate_limits.window_started_at <= v_now - make_interval(secs => p_window_seconds)
          then 1 else private.maaref_ai_rate_limits.request_count + 1 end,
        updated_at = v_now
  returning request_count into v_count;

  return v_count <= p_limit;
end;
$$;

revoke all on function public.consume_maaref_ai_rate_limit(uuid,text,integer,integer) from public, anon, authenticated;
grant execute on function public.consume_maaref_ai_rate_limit(uuid,text,integer,integer) to service_role;

alter table public.maaref_notification_jobs
  add column if not exists claimed_at timestamptz,
  add column if not exists lease_expires_at timestamptz;

create index if not exists maaref_notification_jobs_recoverable_idx
  on public.maaref_notification_jobs(status, lease_expires_at, next_attempt_at)
  where status in ('pending','processing');

create table if not exists public.maaref_notification_push_deliveries (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.maaref_notification_jobs(id) on delete cascade,
  subscription_id uuid not null references public.maaref_push_subscriptions(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','sent','failed','skipped')),
  sent_at timestamptz,
  last_error text,
  updated_at timestamptz not null default now(),
  unique(job_id, subscription_id)
);
alter table public.maaref_notification_push_deliveries enable row level security;
revoke all on public.maaref_notification_push_deliveries from public, anon, authenticated;
grant all on public.maaref_notification_push_deliveries to service_role;
create index if not exists maaref_notification_push_deliveries_job_status_idx
  on public.maaref_notification_push_deliveries(job_id,status);
