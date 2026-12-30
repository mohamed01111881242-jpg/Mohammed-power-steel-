# Maaref remaining release gates — 2026-12-30

## Decision

**NOT READY FOR official production operation.** This register consolidates the outstanding acceptance gates from `MAAREF_PREDEPLOY_ACCEPTANCE_CHECKLIST_2026-12-30.md`, the commercial admin deep audit, the commercial support release-gate review, and the read-only production migration/catalog checks.

This is a branch-only documentation update. It does not merge PR #124, deploy a preview or production alias, apply a migration, change Supabase, or alter customer/company data.

## Verified automated evidence

- PR #124 head `dc7c99692d5d336dbf894c05ef287838943edd1a`: JavaScript and isolated support/courier safeguards passed.
- The disposable full migration replay workflow passed on that PR head. This proves the replay and tests in that workflow's declared scope only; it does not prove all commercial feature-branch migrations or live UI journeys.
- Cloudflare Workers static package dry-run passed. It is not a deployment.
- The feature branch has commercial license/add-on runtime test source files and a workflow definition. A matching successful exact-head run for that workflow was not found in the inspected feature-head workflow runs.
- The commercial support preview deployment workflow succeeded on feature head `f903210f21431662fb74ec327c51025cb52bfef6`; this is not proof of authenticated owner/staff UI acceptance.

## Remaining acceptance gates

| Area | Current evidence | Required before official release |
|---|---|---|
| Candidate identity and artifacts | PR #124 is draft/open; no verified production source commit/artifact binding | Freeze one approved SHA; verify every preview artifact maps to that SHA and contains no unrelated project |
| Customer | Source/static safeguards only; no full real-account journey evidence | Test signup/login/recovery, create/cancel/reopen, ownership isolation, notifications and audit trail |
| Provider / organization | Database tenant isolation and concurrency tests exist; authenticated provider UI journey not established for this exact candidate | Two independent tenant sessions in a local/disposable backend; exercise offers, accept/reject, status, handoff and cross-tenant denial |
| Courier | Private document bucket and approval gates exist in candidate; static/CI evidence only for selected paths | Independent and company courier real-account journeys; wrong-user/wrong-company storage denial; replacement/resubmission; task RPC denial before approval; suspension/withdrawal and in-progress-task handling |
| Platform owner and delegated staff | Admin gate and permission safeguards exist; no real owner/non-owner JWT browser acceptance | Owner and non-owner tests; create/disable staff; capability enforcement; department scope; audit immutability; no global access without explicit server permission |
| Support | Runtime/static checks exist for selected scope/SLA logic; no full UI journey evidence | Two departments/tenants, requester/agent/supervisor/owner sessions; internal-note privacy; transfer, SLA pause/resume/escalation; consented assisted access must remain disabled until secure time-boxed mechanism is implemented |
| Bus / transport | Auto-close policy and prior safeguards are documented | Verify booking, driver offers, capacity, trip auto-close after 90 minutes, notifications, and live-trip change locks with real role sessions |
| Commercial catalog / tenant workspace | 33 name-matched migration candidates located; six later deltas classified; live function catalog shows several deltas absent | Establish exact historic SQL provenance, resolve migration order, run disposable full chain, run commercial RLS/RPC runtime matrix, and test company → plan → license → branch → invoice/settlement with owner and tenant JWTs |
| Notifications / realtime | RPC authorization and queue logic reviewed; no live delivery evidence | Verify recipient isolation, realtime tenant scoping, push preference, retry/duplicate/failure handling and acknowledgement stopping sound |
| Android / devices | APK build/signing evidence is not physical acceptance | Install on supported Android devices; verify login, camera/file upload, GPS, background behavior, push/sound, role navigation and end-to-end task lifecycle |
| Operations / recovery | No verified production backup/restore drill or final rollback evidence | Confirm backup and restore procedure, forward-fix-only migration plan, monitoring, support contact, smoke-test and staged rollback procedure |

## Commercial migration provenance status

- 33/33 production commercial ledger rows have one same-name SQL candidate on `feature/maaref-commercial-platform`.
- Name matching is not byte-level historical proof. Supabase's migration ledger does not include SQL content hashes.
- A sampled support migration was modified in a commit at 2026-12-19 19:52:40Z, later than its hosted ledger version timestamp 20261219195107. The current corrected source cannot be assumed to be the exact bytes originally executed.
- Six later feature-branch commercial migrations are outside those 33 ledger rows. Live catalog inspection found:
  - audit correction function/triggers absent under inspected names;
  - restaurant/delivery permission catalog effect present;
  - separate direct-tenant contact-email signature absent;
  - public menu visibility correction absent in inspected function bodies;
  - hardened license issuance guards absent in inspected function body;
  - add-on request table/RPC lifecycle absent.
- Do not copy, timestamp-rewrite, mark-as-applied, repair the production ledger, or run any of these migrations against production. First recover the exact production-applied SQL from an authorized source (backup, deployment artifact, immutable commit or approved export) and document the chain.

## Hard stop / safety boundaries

1. No merge of PR #124 until the required checks and acceptance gates are satisfied.
2. No production migration, SQL write, RLS/grant change, production data mutation, or secret rotation without explicit approval.
3. No paid browser automation, paid hosting, paid domain, or paid email plan under the current zero-budget constraint.
4. No use of production credentials or production Auth accounts for automated browser tests.
5. No assertion of "production ready" based only on static tests, local disposable replay, or unauthenticated preview.
6. No integration with Maaref/other projects as part of this release gate.

## Immediate safe sequence

1. Recover and verify original commercial migration SQL provenance for all 33 rows, including pre- and post-correction file blobs.
2. Build an exact, ordered disposable replay candidate from the approved source chain; run full migrations and all commercial structural/runtime tests.
3. Wire test-only local Supabase configuration into the customer, provider, courier, owner and support browser tests; provision synthetic identities only inside disposable CI.
4. Run role-isolated browser tests and preserve sanitized logs/screenshots as CI artifacts; never export credentials.
5. Complete Android physical-device acceptance and operational backup/restore/rollback rehearsal.
6. Re-run all checks against one frozen release SHA, then present a separate production deployment proposal for explicit approval.

## Current disposition

- PR #124: draft/open/unmerged.
- Production Supabase: read-only during this audit.
- Commercial source provenance: name mapping complete; exact historical byte provenance unresolved.
- Official release: blocked.

## Addendum — verified CI updates (2026-12-31)

The following evidence was added after the original audit snapshot. It narrows specific test gaps but does not change the official-release decision.

- **PR #126 staff/support authorization:** latest known candidate head is `a4427bd9835db21eb70337ae7a54ac6c17ce7743`. Run `52846181149` completed successfully for the static contract and disposable PostgreSQL runtime job, including the actual support-transfer RPC behavior test. Browser acceptance with real owner/supervisor/support-agent sessions remains outstanding.
- **PR #127 courier approval trigger bindings:** after correcting the static test's trigger-name/regex mismatch, commit `f519b140ec77f6378ace1318fc116d3cf9b8e437` passed run `52851889982` (static contract only). This verifies source-level binding of both the independent-courier and company-courier required-document approval triggers. It is not a runtime SQL or browser acceptance result.
- **PR #125 backup workflow:** run `52844721182` passed the JavaScript syntax and static backup-safeguard checks, including the exporter syntax check. The migration replay run `52844721106` also passed its declared disposable scope. Neither run executed the scheduled backup against the live project, uploaded a real encrypted archive, or performed a restore drill. Required repository secrets and an isolated restore target remain owner-provisioned prerequisites.
- All referenced PRs remain unmerged; no production migration or deployment is authorized by these test results.

### Updated evidence interpretation

The successful CI checks are useful and should be retained, but the following release gates remain unchanged: exact historical migration provenance, complete commercial and courier source replay, authenticated browser acceptance for each role, real backup plus isolated restore drill, Android physical-device acceptance, and a frozen candidate/artifact-to-SHA verification.


### Courier approval guard CI follow-up — 2026-12-31

- PR #127 latest inspected head: `3056a89e487afd9c5ccbe7b94406b508fe4fca95`.
- Push workflow run `52853537174` completed successfully.
- Pull-request workflow run `52853545913` completed successfully; its `static-contract` job passed.
- The preceding run on commit `c5472ad43fe3cc8d1d07574197e8db31579b555e` failed because the test expected a trigger identifier that did not exist in the runtime SQL test. The assertion was corrected to check the actual independent and company trigger names; the subsequent push and pull-request runs above passed.
- Scope remains **static source-contract only**. The SQL catalog test is intentionally withheld until a complete, provenance-verified disposable migration replay is available. No browser acceptance, production migration, merge, or deployment is implied.


### Courier task/route guard regression expansion — 2026-12-31

- PR #127 test branch head after the additional assertions and workflow path coverage: `56178b0f2b0ed4206ca10d172c70652e63694c50`.
- Commit `5109c298ab7e38a4d58204635ea5d1ed8bef902d` expanded the static contract to assert authenticated-courier scoping for task lists and route lookups, rejection of unaccepted-offer route access, withholding of customer destination until pickup, and current approval checks for the independent courier feed. Both push run `52858418173` and pull-request run `52858425678` passed.
- Commit `56178b0f2b0ed4206ca10d172c70652e63694c50` expanded workflow path filters so changes to the company/independent approval migrations, task visibility migration, and courier/admin portal files also trigger the regression workflow. Both push run `52858454284` and pull-request run `52858461802` passed.
- These are static source-contract checks only. They do not execute the SQL catalog/runtime test or prove authenticated browser behavior. The SQL runtime test remains gated on a complete, provenance-verified disposable replay.


### Courier document upload least-privilege follow-up — 2026-12-31

- Source review found that the original company document insert policies accepted any membership in a delivery-company organization, rather than requiring the submitting user to be a registered courier staff member with a matching `delivery_courier_profiles` row.
- Opened draft PR #128: `https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/pull/128`, head `0ae78589f5972d1f0ad5ce1e8b21853ac5a58844`, based on the clean pre-deployment release branch.
- Candidate migration `20261231120000_scope_courier_document_uploads_to_registered_couriers.sql` tightens both document metadata insert and private Storage object insert policies. It preserves the independent-courier path and the authenticated user's UUID folder restriction.
- Static contract passed on both push run `52858626611` and pull-request run `52858642194`.
- This is a source-level least-privilege fix only. Disposable SQL runtime replay, role-isolated browser upload tests, and production deployment remain outstanding. PR #128 is draft/open/unmerged.


#### PR #128 follow-up validation — 2026-12-31

- Added `supabase/tests/courier-document-upload-role-scope-runtime.test.sql` with catalog assertions for the two tightened policies. This SQL test is present for the eventual complete disposable replay and has not been executed.
- The static test now verifies the runtime-test source is present and covers both policy scopes.
- Latest PR #128 head: `30e2fd1c183abdb4eb633920c218a448f3dbef21`.
- Latest push run `52858760413` and pull-request run `52858765842` both completed successfully.
- PR #128 remains draft/open/unmerged. Its mergeable flag was reported true at the latest PR metadata check, but no merge or deployment was performed.


### Courier admin review authorization contract — 2026-12-31

- Expanded PR #127 static checks to assert that document review RPCs require `couriers.manage`, document listing requires `couriers.read`, and the admin portal obtains document metadata through the authorized RPC before creating 120-second signed previews.
- Also asserts that the admin UI routes document and company approval decisions through their dedicated server RPCs.
- Latest PR #127 test head: `bd2ff4b75629495b17537e358531aa1e5333d109`.
- Push run `52859449065` and pull-request run `52859458160` both completed successfully.
- These are source-contract checks only; no authenticated browser session or actual signed-URL authorization test was performed.


### Encrypted backup static regression expansion — 2026-12-31

- PR #125 backup static test now additionally checks Storage path traversal rejection, paginated Auth inventory with a hard safety cap, owner-only file permissions, explicit exclusion of Auth credentials/session secrets, encryption-before-upload ordering, no plaintext archive upload, and uploaded encrypted archive size verification.
- An initial assertion attempt failed because the test regex did not match the exporter source's escaped backslash literal. The assertion was corrected to compare exact source substrings.
- Latest PR #125 head: `201f768948ed86a8b69f0c275ad96117adf4dd4f`.
- JavaScript syntax/static workflow run `52859671367` completed successfully, including `supabase/tests/backup-workflow-static.test.mjs`.
- This does not prove a live encrypted backup upload or a restore drill. No backup secrets were added and no backup was run against the live project.
