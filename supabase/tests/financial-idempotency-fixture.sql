-- Disposable PostgreSQL fixture only. Never run against production.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS commercial;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE OR REPLACE FUNCTION private.is_platform_admin()
RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT coalesce(current_setting('test.platform_admin',true),'false')='true' $$;

CREATE TABLE commercial.resellers(
 id uuid primary key,
 owner_user_id uuid not null,
 status text not null,
 created_at timestamptz not null default now()
);
CREATE TABLE commercial.invoices(
 id uuid primary key,
 reseller_id uuid,
 tenant_id uuid,
 status text not null,
 collection_mode_snapshot text not null,
 amount numeric(12,2) not null,
 maaref_due_amount numeric(12,2) not null,
 currency text not null
);
CREATE TABLE commercial.financial_ledger(
 id bigint generated always as identity primary key,
 invoice_id uuid,
 reseller_id uuid,
 tenant_id uuid,
 event_type text not null,
 amount numeric(12,2) not null,
 currency text not null,
 actor_user_id uuid,
 occurred_at timestamptz not null default now(),
 reference_id uuid,
 metadata jsonb not null default '{}'::jsonb
);
CREATE TABLE commercial.settlement_records(
 id uuid primary key default extensions.gen_random_uuid(),
 invoice_id uuid not null,
 reseller_id uuid not null,
 collection_report_id uuid,
 amount numeric(12,2) not null,
 currency text not null,
 status text not null default 'pending',
 payment_reference text,
 created_by uuid not null,
 created_at timestamptz not null default now(),
 confirmed_by uuid,
 confirmed_at timestamptz,
 review_note text
);

INSERT INTO commercial.resellers(id,owner_user_id,status) VALUES
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','active');
INSERT INTO commercial.invoices(id,reseller_id,tenant_id,status,collection_mode_snapshot,amount,maaref_due_amount,currency) VALUES
('30000000-0000-4000-8000-000000000001',null,'40000000-0000-4000-8000-000000000001','issued','central',1000,1000,'EGP'),
('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','issued','reseller',1000,800,'EGP'),
('30000000-0000-4000-8000-000000000003',null,'40000000-0000-4000-8000-000000000003','issued','central',1000,1000,'EGP'),
('30000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000004','issued','reseller',1000,800,'EGP');
