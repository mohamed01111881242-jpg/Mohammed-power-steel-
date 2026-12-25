
create table if not exists public.platform_financial_entries (
  id uuid primary key default gen_random_uuid(),
  entry_type text not null check (entry_type in ('income','expense')),
  category text not null check (length(trim(category)) > 0),
  description text not null check (length(trim(description)) > 0),
  amount_egp numeric(14,2) not null check (amount_egp > 0),
  entry_date date not null default current_date,
  status text not null default 'posted' check (status in ('posted','void')),
  reference text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists platform_financial_entries_date_idx on public.platform_financial_entries(entry_date desc);
create index if not exists platform_financial_entries_type_status_idx on public.platform_financial_entries(entry_type,status);
alter table public.platform_financial_entries enable row level security;
revoke all on public.platform_financial_entries from anon;
grant select, insert, update, delete on public.platform_financial_entries to authenticated;
drop policy if exists platform_finance_admin_select on public.platform_financial_entries;
create policy platform_finance_admin_select on public.platform_financial_entries for select to authenticated using (private.is_platform_admin());
drop policy if exists platform_finance_admin_insert on public.platform_financial_entries;
create policy platform_finance_admin_insert on public.platform_financial_entries for insert to authenticated with check (private.is_platform_admin() and created_by = (select auth.uid()));
drop policy if exists platform_finance_admin_update on public.platform_financial_entries;
create policy platform_finance_admin_update on public.platform_financial_entries for update to authenticated using (private.is_platform_admin()) with check (private.is_platform_admin());
drop policy if exists platform_finance_admin_delete on public.platform_financial_entries;
create policy platform_finance_admin_delete on public.platform_financial_entries for delete to authenticated using (private.is_platform_admin());
