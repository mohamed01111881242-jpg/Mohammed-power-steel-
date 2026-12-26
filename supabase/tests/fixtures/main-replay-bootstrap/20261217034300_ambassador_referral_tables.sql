-- Exact disposable replay prerequisite reconstructed from read-only production catalog metadata.
-- Never applied to production. These legacy tables predate the tracked migration chain.
create table if not exists public.maaref_ambassadors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  full_name text not null,
  phone text,
  email text,
  referral_code text not null unique,
  status text not null default 'pending',
  commission_rate numeric not null default 5,
  commission_type text not null default 'percent',
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maaref_ambassadors_commission_rate_check check (commission_rate >= 0 and commission_rate <= 100),
  constraint maaref_ambassadors_commission_type_check check (commission_type = any(array['percent','fixed']::text[])),
  constraint maaref_ambassadors_full_name_check check (char_length(trim(full_name)) >= 2 and char_length(trim(full_name)) <= 120),
  constraint maaref_ambassadors_referral_code_check check (referral_code ~ '^[A-Z0-9]{5,20}$'),
  constraint maaref_ambassadors_status_check check (status = any(array['pending','active','suspended','rejected']::text[]))
);

create table if not exists public.maaref_ambassador_referrals (
  id uuid primary key default gen_random_uuid(),
  ambassador_id uuid not null references public.maaref_ambassadors(id) on delete restrict,
  referral_code text not null,
  referred_user_id uuid references auth.users(id) on delete set null,
  referred_organization_id uuid references public.organizations(id) on delete set null,
  source text not null default 'link',
  status text not null default 'clicked',
  reward_base_egp numeric not null default 0,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  registered_at timestamptz,
  converted_at timestamptz,
  constraint maaref_ambassador_referrals_reward_base_egp_check check (reward_base_egp >= 0),
  constraint maaref_ambassador_referrals_status_check check (status = any(array['clicked','registered','qualified','converted','invalid']::text[]))
);

create table if not exists public.maaref_ambassador_commissions (
  id uuid primary key default gen_random_uuid(),
  ambassador_id uuid not null references public.maaref_ambassadors(id) on delete restrict,
  referral_id uuid unique references public.maaref_ambassador_referrals(id) on delete restrict,
  amount_egp numeric not null,
  status text not null default 'pending',
  earned_at timestamptz not null default now(),
  approved_at timestamptz,
  paid_at timestamptz,
  payout_reference text,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint maaref_ambassador_commissions_amount_egp_check check (amount_egp >= 0),
  constraint maaref_ambassador_commissions_status_check check (status = any(array['pending','approved','paid','reversed']::text[]))
);
