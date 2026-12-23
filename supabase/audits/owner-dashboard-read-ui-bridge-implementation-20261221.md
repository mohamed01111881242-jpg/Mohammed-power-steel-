# Owner dashboard read-only UI bridge implementation — 2026-12-21

## Implemented on feature branch

The standalone `commercial-owner-command-center-preview.html` now includes a dedicated "owner test data" panel with five on-demand read sections:
1. Owner summary — `commercial_owner_dashboard()`
2. Companies/resellers — `commercial_owner_admin_directory()`
3. Access targets — `commercial_owner_access_targets()`
4. Finance — `commercial_owner_financial_dashboard()`
5. Support — `commercial_owner_support_dashboard()`

The HTML loads `supabase/owner-preview/owner-read-ui-bridge.mjs`, which uses the previously implemented `owner-read-adapter.mjs`. The panel renders record counts only, not PII or financial row details. Each section is fetched only after an explicit click; finance and support are not polled. Errors are displayed explicitly and do not fall back to demo data.

## Safety behavior

- The adapter rejects the production Supabase project URL and all non-local/non-`.test` hosts.
- The adapter requires an authenticated session before each RPC.
- Only the five reviewed read-only public RPCs are callable.
- No table CRUD, mutation RPC, Storage operation, localStorage persistence, or service-role key was added.
- The bridge can be initialized by supplying `window.MAAREF_OWNER_TEST_RUNTIME = { supabase, supabaseUrl }` before the module loads, or by calling `window.maarefConnectOwnerReadUi({ supabase, supabaseUrl })` after loading.
- The preview intentionally reports "not connected" if no isolated client is supplied.

## CI evidence

Workflow: `Owner read adapter isolated tests`  
Run: `50790659426`  
Commit: `2f1cab1371f1c3b4050617813b701e9c4075fc88`  
Result: completed / success.

The Node 22 test job ran all nine tests:
- seven existing adapter security/contract tests;
- UI bridge rendering/read RPC test;
- UI bridge production-endpoint rejection test.

All nine passed.

## What this does not prove

- No Supabase local database was available in the execution environment.
- No migration replay was performed.
- No real owner/non-owner/anonymous identities were tested against a database.
- No live RPC was called.
- No production connection was made.
- The preview deployment workflow for the latest commit was still pending at the time of this report.
- The existing 120-page preview remains largely localStorage/demo functionality; this bridge connects only the five reviewed read sections once an isolated authenticated client is supplied.

## Remaining gate to actual live test connection

1. Recover the authoritative missing migration sources and resolve duplicate versions.
2. Provision/run a free isolated local Supabase stack and replay the baseline.
3. Create synthetic owner, non-owner, and anonymous test identities.
4. Supply the local URL and anon key to a browser client without committing credentials; sign in as the synthetic owner.
5. Execute the five RPCs against the isolated database and test denied identities.
6. Only after successful runtime/RLS checks, map returned values into the corresponding main dashboard workspaces. Keep all writes disabled until separately reviewed.

No production changes, main-branch merge, manual workflow dispatch, paid resource, or live database call was performed.
