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
 legal_name text not null check (char_length(btrim(legal_name)) between 2 and 180),
 status text not null check (status in ('pending','active','suspended','terminated')),
 collection_mode text not null check (collection_mode in ('central','reseller')),
 contract_starts_at timestamptz,
 contract_ends_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check (contract_ends_at is null or contract_starts_at is null or contract_ends_at>contract_starts_at)
);
CREATE TABLE commercial.invoices(
 id uuid primary key,
 invoice_number text not null unique,
 tenant_id uuid not null,
 license_id uuid not null,
 reseller_id uuid,
 source_type text not null check (source_type in ('direct','reseller')),
 status text not null check (status in ('issued','partially_paid','paid','void')),
 collection_mode_snapshot text not null check (collection_mode_snapshot in ('central','reseller','direct')),
 amount numeric(12,2) not null check (amount>0),
 commission_type_snapshot text not null check (commission_type_snapshot in ('none','percent','fixed')),
 commission_value_snapshot numeric(12,2) not null default 0 check (commission_value_snapshot>=0),
 reseller_commission_amount numeric(12,2) not null default 0 check (reseller_commission_amount>=0 and reseller_commission_amount<=amount),
 maaref_due_amount numeric(12,2) not null check (maaref_due_amount>=0 and maaref_due_amount=amount-reseller_commission_amount),
 currency text not null check (currency ~ '^[A-Z]{3}
CREATE TABLE commercial.financial_ledger(
 id bigint generated always as identity primary key,
 invoice_id uuid not null,
 reseller_id uuid,
 tenant_id uuid not null,
 event_type text not null check (event_type in ('invoice_issued','central_payment_confirmed','reseller_collection_reported','reseller_collection_verified','reseller_remittance_reported','reseller_remittance_confirmed','reseller_remittance_rejected','collection_report_rejected','invoice_voided','adjustment','reversal')),
 amount numeric(12,2) not null check (amount<>0),
 currency text not null check (currency ~ '^[A-Z]{3}
CREATE TABLE commercial.settlement_records(
 id uuid primary key default extensions.gen_random_uuid(),
 invoice_id uuid not null,
 reseller_id uuid not null,
 collection_report_id uuid,
 amount numeric(12,2) not null,
 currency text not null,
 status text not null default 'pending' check (status in ('pending','confirmed','rejected')),
 payment_reference text,
 created_by uuid not null,
 created_at timestamptz not null default now(),
 confirmed_by uuid,
 confirmed_at timestamptz,
 review_note text,
 check ((status='pending' and confirmed_by is null and confirmed_at is null)
     or (status<>'pending' and confirmed_by is not null and confirmed_at is not null))
);

INSERT INTO commercial.resellers(id,owner_user_id,legal_name,status,collection_mode) VALUES
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','Fixture Reseller','active','reseller');
INSERT INTO commercial.invoices(
 id,invoice_number,tenant_id,license_id,reseller_id,source_type,status,collection_mode_snapshot,
 amount,commission_type_snapshot,commission_value_snapshot,reseller_commission_amount,maaref_due_amount,
 currency,issued_by,terms_snapshot
) VALUES
('30000000-0000-4000-8000-000000000001','FIX-001','40000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001',null,'direct','issued','direct',1000,'none',0,0,1000,'EGP','10000000-0000-4000-8000-000000000001','{}'),
('30000000-0000-4000-8000-000000000002','FIX-002','40000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','reseller','issued','reseller',1000,'percent',20,200,800,'EGP','10000000-0000-4000-8000-000000000001','{}'),
('30000000-0000-4000-8000-000000000003','FIX-003','40000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000003',null,'direct','issued','direct',1000,'none',0,0,1000,'EGP','10000000-0000-4000-8000-000000000001','{}'),
('30000000-0000-4000-8000-000000000004','FIX-004','40000000-0000-4000-8000-000000000004','60000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000001','reseller','issued','reseller',1000,'percent',20,200,800,'EGP','10000000-0000-4000-8000-000000000001','{}');
),
 issued_at timestamptz not null default now(),
 due_at timestamptz,
 issued_by uuid not null,
 terms_snapshot jsonb not null default '{}'::jsonb check (jsonb_typeof(terms_snapshot)='object'),
 created_at timestamptz not null default now(),
 billing_period_start date,
 billing_period_end date,
 check ((source_type='direct' and reseller_id is null and collection_mode_snapshot='direct')
     or (source_type='reseller' and reseller_id is not null and collection_mode_snapshot in ('central','reseller'))),
 check ((billing_period_start is null and billing_period_end is null)
     or (billing_period_start is not null and billing_period_end is not null and billing_period_end>=billing_period_start))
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
),
 actor_user_id uuid,
 occurred_at timestamptz not null default now(),
 reference_id uuid,
 metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object')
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
),
 issued_at timestamptz not null default now(),
 due_at timestamptz,
 issued_by uuid not null,
 terms_snapshot jsonb not null default '{}'::jsonb check (jsonb_typeof(terms_snapshot)='object'),
 created_at timestamptz not null default now(),
 billing_period_start date,
 billing_period_end date,
 check ((source_type='direct' and reseller_id is null and collection_mode_snapshot='direct')
     or (source_type='reseller' and reseller_id is not null and collection_mode_snapshot in ('central','reseller'))),
 check ((billing_period_start is null and billing_period_end is null)
     or (billing_period_start is not null and billing_period_end is not null and billing_period_end>=billing_period_start))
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
