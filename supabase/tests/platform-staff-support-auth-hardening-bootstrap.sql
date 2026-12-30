-- Disposable PostgreSQL contract harness only. Never run against Supabase production.
create role anon nologin;
create role authenticated nologin;
create schema auth;
create schema private;
create table auth.users (id uuid primary key, email text);
create function auth.uid() returns uuid
language sql stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create table public.platform_admins (user_id uuid primary key references auth.users(id), granted_at timestamptz default now(), note text);
create table public.profiles (id uuid primary key references auth.users(id), full_name text, phone text);
create table public.platform_admin_staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  permissions text[] not null default '{}',
  is_active boolean not null default true,
  granted_by uuid not null references auth.users(id),
  support_departments text[] not null default '{}',
  granted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_admin_staff_permissions_allowed check (
    permissions <@ array[
      'users.read','users.review','organizations.read','organizations.moderate',
      'requests.read','requests.review','subscriptions.read','subscriptions.manage',
      'finance.read','finance.manage','delivery.read','delivery.manage','ai.read','ai.manage',
      'reports.read','settings.read','transport.read','transport.manage','city.read','city.manage',
      'support.read','support.manage','safety.read','safety.manage','couriers.read','couriers.manage'
    ]::text[]
  )
);
create table public.platform_admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create function private.is_platform_admin()
returns boolean language sql stable
as $$
  select exists (
    select 1 from public.platform_admins a where a.user_id = auth.uid()
  )
$$;
create function public.admin_check_platform_permission(p_permission text)
returns boolean language sql stable
as $$ select false $$;
