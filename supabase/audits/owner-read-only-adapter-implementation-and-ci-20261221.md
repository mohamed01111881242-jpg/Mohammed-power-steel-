# Owner Read-Only Adapter Implementation and CI Result — 2026-12-21

## Scope
Implemented only on `feature/maaref-commercial-platform`. No merge to `main`, no production database calls, no schema/grant/RLS changes, and no owner UI wiring.

## Added files
1. `supabase/owner-preview/owner-read-adapter.mjs`
   - Dependency-injected Supabase client; does not initialize a client or embed credentials.
   - Refuses non-local/non-`.test` endpoints and explicitly refuses the known production Supabase project URL.
   - Requires an authenticated session before each request.
   - Calls only these five no-argument public RPCs:
     - `commercial_owner_dashboard`
     - `commercial_owner_admin_directory`
     - `commercial_owner_access_targets`
     - `commercial_owner_financial_dashboard`
     - `commercial_owner_support_dashboard`
   - Validates the documented top-level response arrays and support metrics.
   - Maps SQLSTATE `42501` to an explicit owner-forbidden error.
   - Exposes no mutation methods, direct table access, storage access, or browser persistence.

2. `supabase/owner-preview/owner-read-adapter.test.mjs`
   - Uses Node's built-in test runner and mocked Supabase client.
   - Tests isolated-target enforcement, authentication gating, exact RPC names, envelope validation, permission-denied mapping, RPC failure propagation, and absence of mutation methods.

3. `.github/workflows/test-owner-read-adapter.yml`
   - Runs `node --test supabase/owner-preview/owner-read-adapter.test.mjs` on pushes to the feature branch when adapter/workflow files change.
   - Requires no database, secrets, Supabase CLI, Docker, or paid service.

## CI result
- Workflow run: `50781505525`
- Workflow: Owner read adapter isolated tests
- Commit: `1af0bfa6197d2221470fabf7fb3d2b0f68946581`
- Result: **completed / success**
- Job: `adapter-tests`
- Steps: checkout succeeded; Node.js setup succeeded; mocked adapter tests succeeded.

## What this proves
The adapter module loads under Node.js 22 and its mocked contract/security tests pass in GitHub Actions.

## What this does not prove
- No actual Supabase instance was contacted.
- No owner, non-owner, or anonymous identity was exercised against PostgreSQL.
- No migration replay was attempted.
- No browser session, UI integration, or live owner data was tested.
- The existing 120-section owner HTML remains unchanged and local-only.
- No production RPC was invoked.

## Next gate
Resolve the isolated local migration replay blockers and obtain a disposable local Supabase runtime. Then run identity/authorization tests against synthetic records before considering any UI integration. Keep all mutation RPCs disabled.
