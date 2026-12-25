create table public.maaref_authz_probe (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  marker text not null
);
alter table public.maaref_authz_probe enable row level security;
grant select on public.maaref_authz_probe to anon, authenticated;
create policy maaref_authz_probe_owner_or_admin
  on public.maaref_authz_probe
  for select to authenticated
  using (
    owner_id = (select auth.uid())
    or coalesce((select auth.jwt() -> 'app_metadata' ->> 'platform_role'), '') = 'admin'
  );
