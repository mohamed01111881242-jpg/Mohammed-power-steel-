alter table qafla.ai_approval_requests
  add column if not exists execution_status text not null default 'not_required',
  add column if not exists executed_at timestamptz,
  add column if not exists execution_error text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='qafla.ai_approval_requests'::regclass
      and conname='ai_approval_requests_execution_status_check'
  ) then
    alter table qafla.ai_approval_requests
      add constraint ai_approval_requests_execution_status_check
      check (execution_status in ('not_required','pending','executing','executed','failed'));
  end if;
end $$;

create index if not exists qafla_ai_approval_execution_idx
on qafla.ai_approval_requests(tenant_id,status,execution_status,created_at desc);