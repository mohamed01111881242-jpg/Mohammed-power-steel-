
create table if not exists public.ai_action_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid references auth.users(id) on delete set null,
  organization_id uuid references public.organizations(id) on delete set null,
  source text not null default 'platform-assistant',
  action_key text not null,
  action_label text not null,
  status text not null default 'completed'
    check (status in ('suggested','awaiting_approval','approved','rejected','executed','failed','cancelled','completed')),
  risk_level text not null default 'low'
    check (risk_level in ('low','medium','high','critical')),
  requires_approval boolean not null default false,
  summary text not null default '',
  metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint ai_action_log_summary_length check (char_length(summary) <= 1200)
);

create index if not exists ai_action_log_created_at_idx
  on public.ai_action_log (created_at desc);
create index if not exists ai_action_log_status_created_idx
  on public.ai_action_log (status, created_at desc);
create index if not exists ai_action_log_actor_created_idx
  on public.ai_action_log (actor_user_id, created_at desc);

create table if not exists public.ai_action_approvals (
  id uuid primary key default gen_random_uuid(),
  action_log_id uuid not null unique references public.ai_action_log(id) on delete cascade,
  requested_by uuid references auth.users(id) on delete set null,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','expired','cancelled')),
  decision_note text,
  decided_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  constraint ai_action_approval_note_length check (decision_note is null or char_length(decision_note) <= 1000)
);

create index if not exists ai_action_approvals_pending_created_idx
  on public.ai_action_approvals (status, created_at desc);

alter table public.ai_action_log enable row level security;
alter table public.ai_action_approvals enable row level security;

drop policy if exists ai_action_log_admin_select on public.ai_action_log;
create policy ai_action_log_admin_select
  on public.ai_action_log for select to authenticated
  using ((select private.is_platform_admin()));

drop policy if exists ai_action_approvals_admin_select on public.ai_action_approvals;
create policy ai_action_approvals_admin_select
  on public.ai_action_approvals for select to authenticated
  using ((select private.is_platform_admin()));

drop policy if exists ai_action_approvals_admin_update on public.ai_action_approvals;
create policy ai_action_approvals_admin_update
  on public.ai_action_approvals for update to authenticated
  using ((select private.is_platform_admin()) and status = 'pending')
  with check (
    (select private.is_platform_admin())
    and status in ('approved','rejected')
    and decided_by = (select auth.uid())
    and decided_at is not null
  );

drop policy if exists ai_action_log_admin_update on public.ai_action_log;
create policy ai_action_log_admin_update
  on public.ai_action_log for update to authenticated
  using ((select private.is_platform_admin()) and status = 'awaiting_approval')
  with check (
    (select private.is_platform_admin())
    and status in ('approved','rejected')
  );

revoke all on public.ai_action_log from public, anon, authenticated;
revoke all on public.ai_action_approvals from public, anon, authenticated;
grant select on public.ai_action_log to authenticated;
grant select on public.ai_action_approvals to authenticated;
grant update (status) on public.ai_action_log to authenticated;
grant update (status, decision_note, decided_by, decided_at) on public.ai_action_approvals to authenticated;
grant all on public.ai_action_log to service_role;
grant all on public.ai_action_approvals to service_role;

create or replace function public.decide_ai_action_approval(
  p_approval_id uuid,
  p_decision text,
  p_note text default null
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_approval public.ai_action_approvals%rowtype;
  v_status text;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'غير مصرح: صلاحية مدير المنصة مطلوبة' using errcode = '42501';
  end if;

  if p_decision not in ('approved','rejected') then
    raise exception 'قرار غير صالح' using errcode = '22023';
  end if;

  if p_note is not null and char_length(p_note) > 1000 then
    raise exception 'الملاحظة أطول من المسموح' using errcode = '22023';
  end if;

  update public.ai_action_approvals
     set status = p_decision,
         decision_note = nullif(trim(coalesce(p_note,'')), ''),
         decided_by = auth.uid(),
         decided_at = now()
   where id = p_approval_id
     and status = 'pending'
  returning * into v_approval;

  if not found then
    raise exception 'طلب الموافقة غير موجود أو سبق اتخاذ قرار بشأنه' using errcode = 'P0002';
  end if;

  v_status := case when p_decision = 'approved' then 'approved' else 'rejected' end;
  update public.ai_action_log
     set status = v_status
   where id = v_approval.action_log_id
     and status = 'awaiting_approval';

  return jsonb_build_object(
    'success', true,
    'approval_id', v_approval.id,
    'status', v_approval.status,
    'decided_at', v_approval.decided_at
  );
end;
$$;

revoke all on function public.decide_ai_action_approval(uuid,text,text) from public, anon;
grant execute on function public.decide_ai_action_approval(uuid,text,text) to authenticated;
