# Financial mutation idempotency and void-invoice review — design checkpoint

Date: 2026-12-25
Branch: `reconcile/main-dev-safety-2026-12-24`

## Safety boundary
This is a design and verification checkpoint only. No live database writes, DDL, function replacement, grant changes, migrations, deployments, or main-branch changes were performed.

## Schema facts verified read-only
- `commercial.financial_ledger` has a bigint primary key, invoice/event/amount/currency/actor/reference/metadata fields, but no dedicated idempotency key.
- `commercial.settlement_records` has a UUID primary key, invoice/reseller/amount/status/payment_reference/created_by fields, but no dedicated idempotency key or uniqueness constraint for a request.
- `commercial.collection_reports` has a UUID primary key and payment_reference, but no request idempotency key.
- Existing indexes on the ledger are invoice/time and reseller/time; settlement records have reseller/time; collection reports have invoice/time. None enforce request uniqueness.
- `commercial_owner_confirm_central_payment(uuid,numeric,text)` returns void and writes a ledger row. The payment reference is only metadata, not a uniqueness key.
- `commercial_reseller_report_remittance(uuid,numeric,text)` returns a new settlement UUID and writes a ledger row on every accepted invocation.
- Both functions lock the invoice and enforce amount ceilings, but those checks alone do not make retries idempotent.

## Proposed server-side idempotency contract
Use a dedicated request table rather than treating a bank/payment reference as a request key.

Suggested columns:
- `actor_user_id uuid NOT NULL`
- `operation_key text NOT NULL` (allow-listed values such as `central_payment_confirm`, `reseller_remittance_report`)
- `idempotency_key uuid NOT NULL` (generated once by the client per deliberate submit)
- `request_hash bytea NOT NULL` (SHA-256 over canonical, normalized operation + invoice + amount + currency + normalized payment reference)
- `result_entity_id text` (ledger bigint ID or settlement UUID, serialized without loss)
- `created_at timestamptz NOT NULL DEFAULT now()`
- unique constraint on `(actor_user_id, operation_key, idempotency_key)`

Required transaction sequence inside each SECURITY DEFINER RPC:
1. Authenticate and perform the existing owner/reseller authorization.
2. Normalize and validate all request inputs; compute the canonical SHA-256 hash on the server.
3. Insert the idempotency row with `ON CONFLICT DO NOTHING`, then select that exact row `FOR UPDATE`.
4. If stored hash differs, reject key reuse with different payload.
5. If a result is already stored, return the original result without creating another ledger/settlement event.
6. Otherwise execute the existing invoice lock, status/ownership checks, amount ceiling, business inserts and ledger insert.
7. Store the resulting ledger ID or settlement ID in the idempotency row and commit in the same transaction.

Concurrency properties:
- The unique key serializes concurrent requests using the same actor/operation/key.
- A matching retry returns the original result.
- Reusing a key with a different payload fails closed.
- Different keys remain distinct deliberate operations; the key must be retained across network retries and regenerated only for a new user-intended payment.
- A payment reference is supporting business metadata, not an idempotency key.

## RPC migration compatibility blocker
Do not merely add overloaded RPC signatures and leave the old signatures callable. PostgREST may see ambiguous overloads, and the old callable functions would bypass idempotency. Before implementation:
- enumerate dependent views/functions/triggers and all client RPC callers;
- choose a versioned RPC name or a controlled replacement strategy;
- revoke/drop the old callable entry point only after all callers are migrated;
- reapply least-privilege EXECUTE grants and verify anon/authenticated ACLs;
- preserve `SECURITY DEFINER`, empty `search_path`, explicit authorization, row locks and audit/ledger behavior.

## Additional void-invoice guard finding
Read-only source inspection shows `commercial_owner_review_collection_report` also locks its invoice but does not reject a void invoice before verifying a collection report. Therefore F-01 must cover both:
- remittance report creation and remittance confirmation;
- collection-report verification.
Rejecting a report against a void invoice should remain allowed so operators can close the pending item without recording a payment.

## Required disposable-database regression matrix
1. First central payment request writes exactly one ledger event and returns its stable result.
2. Same actor/key/same payload repeated sequentially returns same result; ledger count unchanged.
3. Same actor/key/same payload repeated concurrently returns same result; ledger count remains one.
4. Same actor/key/different amount or invoice is rejected; no extra event.
5. Different key for a legitimate second partial payment creates one additional event only if total remains within invoice amount.
6. Same five cases for reseller remittance; settlement row and ledger row remain one-per-request.
7. Two different keys concurrently competing for remaining balance cannot exceed invoice due amount.
8. A void invoice cannot accept a new remittance report or a verified collection report.
9. A pending remittance/collection report on a void invoice can be rejected, but cannot be confirmed/verified.
10. Unauthorized users and anon cannot execute mutation RPCs.
11. Transaction rollback after a simulated ledger insert failure leaves neither a business row nor a completed idempotency result.
12. Verify all existing ledger event types, invoice statuses, commission snapshots and audit metadata remain unchanged for successful operations.

## Release gate
This work is not production-ready until the migration is replayed against an exact disposable clone of the current schema, the concurrency matrix passes, ACLs are verified, and a reviewed deployment window is explicitly approved. The current checkout fail-closed gate remains unchanged.


## Follow-up hardening — 2026-12-25
- The disposable finance fixture now mirrors the live invoice source/collection-mode relationship, invoice amount/commission/due constraints, invoice status and currency checks, reseller status/collection-mode checks, ledger event/amount/currency/metadata checks, and settlement status/confirmation consistency.
- The fixture deliberately does not claim to be an exact production clone: it omits external foreign-key dependencies (auth users, tenants, licenses, and collection reports), production triggers, RLS policies, and unrelated indexes. Exact-schema replay remains a release gate.
- V2 reseller retry ordering was hardened: an already committed same-actor/same-operation/same-key/same-payload retry returns its stable settlement ID before checking the reseller's current active status. A new mutation still requires an active reseller. This avoids a timeout retry changing behavior after a later suspension.
- Regression coverage now includes both RPC ACLs, central and reseller amount caps, void-invoice rejection, and stable retry after reseller suspension. Concurrent same-key retry coverage remains in the disposable PostgreSQL workflow.
- No production schema, data, RPC, or permissions were changed.


## Disposable PostgreSQL 17 runtime verification — 25 December 2026

Latest successful workflow: 51799812287.

The workflow applies the v2 idempotency proposal and the legacy void-invoice guard proposal to a disposable PostgreSQL 17 database, then runs sequential, authorization, rollback, and concurrency tests.

Verified:
- same actor/key/same payload returns the original result and does not duplicate ledger or settlement rows;
- same key with a changed amount is rejected;
- central payments and reseller remittances remain within invoice/due limits;
- two concurrent requests with the same key produce one durable result;
- two concurrent different keys competing for the remaining balance produce exactly one accepted mutation, with totals 725.00 central and 625.00 reseller in the fixture;
- injected ledger insertion failure rolls back the idempotency row and all business/ledger side effects;
- legacy remittance creation and confirmation, and legacy collection verification, reject void invoices;
- pending remittance/collection reports on void invoices can still be rejected for closure;
- anon execution is denied while the existing authenticated and service_role grants remain intact.

The exact live production ACLs were read-only inspected before building the disposable baseline. No production schema, RPC, grant, invoice, settlement, or ledger row was changed. Legacy RPCs remain callable in production and therefore require a coordinated migration/caller cutover before full idempotency can be considered live.
