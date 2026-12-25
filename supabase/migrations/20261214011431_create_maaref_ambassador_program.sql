
create table if not exists public.maaref_ambassadors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  full_name text not null check (char_length(trim(full_name)) between 2 and 120),
  phone text,
  email text,
  referral_code text not null unique check (referral_code ~ '^[A-Z0-9]{5,20}$'),
  status text not null default 'pending' check (status in ('pending','active','suspended','rejected')),
  commission_rate numeric(6,2) not null default 5 check (commission_rate >= 0 and commission_rate <= 100),
  commission_type text not null default 'percent' check (commission_type in ('percent','fixed')),
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.maaref_ambassador_referrals (
  id uuid primary key default gen_random_uuid(),
  ambassador_id uuid not null references public.maaref_ambassadors(id) on delete restrict,
  referral_code text not null,
  referred_user_id uuid references auth.users(id) on delete set null,
  referred_organization_id uuid references public.organizations(id) on delete set null,
  source text not null default 'link',
  status text not null default 'clicked' check (status in ('clicked','registered','qualified','converted','invalid')),
  reward_base_egp numeric(12,2) not null default 0 check (reward_base_egp >= 0),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  registered_at timestamptz,
  converted_at timestamptz
);

create unique index if not exists maaref_ambassador_referrals_user_once
  on public.maaref_ambassador_referrals(referred_user_id)
  where referred_user_id is not null;
create index if not exists maaref_ambassador_referrals_ambassador_created
  on public.maaref_ambassador_referrals(ambassador_id, created_at desc);

create table if not exists public.maaref_ambassador_commissions (
  id uuid primary key default gen_random_uuid(),
  ambassador_id uuid not null references public.maaref_ambassadors(id) on delete restrict,
  referral_id uuid unique references public.maaref_ambassador_referrals(id) on delete restrict,
  amount_egp numeric(12,2) not null check (amount_egp >= 0),
  status text not null default 'pending' check (status in ('pending','approved','paid','reversed')),
  earned_at timestamptz not null default now(),
  approved_at timestamptz,
  paid_at timestamptz,
  payout_reference text,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists maaref_ambassador_commissions_ambassador_status
  on public.maaref_ambassador_commissions(ambassador_id, status, earned_at desc);

alter table public.maaref_ambassadors enable row level security;
alter table public.maaref_ambassador_referrals enable row level security;
alter table public.maaref_ambassador_commissions enable row level security;

drop policy if exists maaref_ambassadors_admin_all on public.maaref_ambassadors;
create policy maaref_ambassadors_admin_all on public.maaref_ambassadors
  for all to authenticated
  using ((select private.is_platform_admin()))
  with check ((select private.is_platform_admin()));

drop policy if exists maaref_ambassador_referrals_admin_all on public.maaref_ambassador_referrals;
create policy maaref_ambassador_referrals_admin_all on public.maaref_ambassador_referrals
  for all to authenticated
  using ((select private.is_platform_admin()))
  with check ((select private.is_platform_admin()));

drop policy if exists maaref_ambassador_commissions_admin_all on public.maaref_ambassador_commissions;
create policy maaref_ambassador_commissions_admin_all on public.maaref_ambassador_commissions
  for all to authenticated
  using ((select private.is_platform_admin()))
  with check ((select private.is_platform_admin()));

grant select, insert, update, delete on public.maaref_ambassadors to authenticated;
grant select, insert, update, delete on public.maaref_ambassador_referrals to authenticated;
grant select, insert, update, delete on public.maaref_ambassador_commissions to authenticated;
