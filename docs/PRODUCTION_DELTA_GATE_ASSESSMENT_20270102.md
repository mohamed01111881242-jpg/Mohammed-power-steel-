# Production Delta Gate Assessment — 2027-01-02

## Scope and safety
This assessment records read-only observations from the active Supabase production project and repository state. No production DDL, DML, grants, auth settings, migrations, deployment, or feature flags were changed.

## Verified production observations

### Restaurant external delivery dispatch
- `public.restaurant_external_delivery_dispatch` exists.
- Its live status check currently permits only `pending`, `accepted`, `rejected`, and `cancelled`; `expired` is not permitted.
- A unique constraint exists on `(delivery_request_id, delivery_organization_id)`.
- A partner priority check exists for values 1 through 20.
- The inspected live table does not expose `turn_started_at` or `response_deadline_at`.
- The earlier production catalog inspection found no SLA listing RPC and no scheduled three-minute SLA job.
- Therefore the three-minute partner-turn workflow is PARTIAL, not safe to apply as an isolated migration. The full function bodies, lock order, RLS, grants, and scheduler behavior must be reconciled and tested together.

### Bus
- Existing production bus objects include routes, stops, trips, bookings, driver profiles, dispatch attempts, fare rules, waitlist, and support objects.
- No `bus_commute_*` tables or matching RPCs were found in the inspected catalog.
- This indicates a separate recurring-commute capability gap; it does not mean the existing bus booking system is absent.

### Commercial add-ons
- Production has commercial tenant, license, entitlement, branding, branch, membership, and organization-link tables.
- No `commercial.addon_requests` table or matching add-on lifecycle RPCs were found in the inspected catalog.
- Add-on lifecycle should be delivered as a new forward-only feature, not by replaying historical migrations blindly.

### Security review
- Supabase advisor reported one anonymous-executable SECURITY DEFINER storefront RPC: `public.commercial_public_tenant_storefront(text,text)`.
- Its current ACL includes anon and authenticated. The function appears designed to serve public tenant storefront data, so revoking access without a contract and regression test could break public menus. Review returned fields, tenant/license filtering, and grants before changing anything.
- Advisor also reported leaked-password protection disabled and 303 authenticated-executable SECURITY DEFINER functions. These are review queues, not proof that every function is exploitable. Classify by intended caller and enforce least privilege in targeted changes only.

## Release decisions
1. Do not apply the three-minute delivery SLA migrations until the full live function definitions and the migration chain have been reconciled and replayed together against a production-shaped disposable database.
2. Implement recurring bus commute as an additive, isolated migration set with capacity, allocation uniqueness, offer expiry, tenant isolation, and concurrency tests.
3. Implement commercial add-on request lifecycle as an additive migration set with tenant-scoped RLS, explicit state transitions, audit trail, and role-specific RPC grants.
4. Keep sports isolated and hidden from public discovery until its independent release gates pass.
5. Keep restaurant/order/delivery release independent from sports.
6. Do not merge or deploy this audit branch as a production change. It is documentation only.

## Remaining evidence required before production
- Body-level reconciliation of every relevant repository migration against live catalog and live function definitions, including exact/equivalent/partial/missing/conflicting classifications.
- Disposable database replay from a production schema snapshot or equivalent sanitized schema baseline.
- Proof of backup availability and a separately executed restore drill.
- Browser/device acceptance for customer, restaurant, and courier flows.
- Verified real notification provider delivery and operational monitoring/rollback evidence.

## Current state
- PR #137 remains open and Draft; it is not merged.
- The inspected production project was not modified.
- CI success on disposable databases is not production readiness.
