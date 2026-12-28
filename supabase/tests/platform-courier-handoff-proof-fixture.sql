create schema if not exists private;

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end
$roles$;

create table public.delivery_handoff_codes (
  id uuid primary key default gen_random_uuid(),
  assignment_source text not null,
  assignment_id uuid not null,
  delivery_request_id uuid not null,
  courier_user_id uuid not null,
  used_at timestamptz
);

create table public.delivery_handoff_proofs (
  id uuid primary key default gen_random_uuid(),
  assignment_source text not null,
  assignment_id uuid not null,
  delivery_request_id uuid not null,
  courier_user_id uuid not null,
  proof_photo_url text,
  signature_text text,
  verified_at timestamptz
);

create table public.platform_delivery_assignments (
  id uuid primary key,
  delivery_request_id uuid not null,
  courier_user_id uuid not null,
  status text not null
);
