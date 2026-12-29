# Support and bookings access regression plan

Date: 2026-12-29

## Scope and safety

This review concerns the Maaref support console and its support-ticket RPC authorization. It does not change booking ownership, payment, payout, settlement, or source booking records.

Production is not used as a test fixture. Read-only inspection of the live project returned no support-case or active support-staff aggregate rows, so there are no production tickets or staff assignments to use for acceptance testing. No production users, tickets, or synthetic personal data were created.

## Current production authorization behavior

Live definitions were retrieved read-only from the Maaref Supabase project for:
- `support_list_queue(text,text)`
- `support_get_case_messages(uuid)`
- `support_get_case_context(uuid)`
- `support_get_assignment_history(uuid)`
- `support_reply_case(uuid,text,text,boolean)`
- `support_transfer_case(uuid,uuid,text)`

The candidate migration preserves all six identity argument signatures and return table/scalar shapes. It retains existing notification dispatch, SLA updates, manager bypass, requester access, and transfer-target validation. It adds a current-department membership check for already-assigned agents on queue, message, context, history, reply/status, and transfer/release paths.

Observed existing rules retained by the candidate:
- Ordinary support agents see assigned tickets; support managers retain queue-wide oversight.
- Claiming an unassigned ticket requires `support.manage`.
- The automatic routing function treats `all`, the matching department, and `general` as eligible scopes. The candidate helper follows this existing fallback convention.
- Assigned agents currently may reply, add internal notes, change supported ticket statuses, and transfer/release their own tickets. Those capabilities are retained, not silently redesigned.
- Requesters retain access to their own ticket and public messages; internal notes remain hidden from requesters.

## Isolated regression harness

Files:
- `supabase/tests/support-department-access-fixture.sql`: synthetic auth users, staff, support case, messages, linked service request, assignment history, and isolated-only assertion helper.
- `supabase/tests/support-department-access-regression.sql`: positive and negative authorization tests.
- `.github/workflows/support-department-access-isolated.yml`: disposable PostgreSQL 17 plus Playwright/Chromium workflow.
- `playwright.config.cjs` and `supabase/tests/support-ui.spec.cjs`: browser smoke checks using a local static server and mocked signed-out Supabase auth.

### Owner-only staff administration added\n\nThe supervisor app now includes an owner-only staff console backed by the existing `admin_list_platform_staff`, `admin_set_platform_staff`, and `support_set_agent_departments` RPCs. It accepts an already-registered account UUID, lets the owner set an allowlisted permission set and active state, and applies support department scopes separately. It does not create Auth accounts or request passwords. The UI reloads current support scopes before editing active support agents. CI includes owner-save and non-owner visibility browser tests.\n\n### Verified in CI

Latest complete successful run:
- [GitHub Actions run 52413738439](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52413738439)
- Commit: `118e513202e28af829ecd9c2b5da0aae393d40ee`
- Disposable PostgreSQL fixture: passed.
- Candidate migration application to disposable database: passed.
- Positive/negative SQL regression checks: passed.
- Playwright installation and Chromium installation: passed.
- Support UI signed-out visibility and 360px viewport checks: passed.

The regression coverage includes:
1. Matching active agent can access the assigned case through the permitted paths.
2. Removing the assigned agent's department revokes access.
3. Inactive staff cannot retain access.
4. Removing `support.read` revokes access.
5. Wrong-department staff are denied.
6. `all` scope retains broad access.
7. `general` scope follows the existing automatic-routing fallback, including a transport case.
8. Transfer to a target outside the case department is rejected.
9. Support manager retains oversight.
10. Requester retains own-case/public-message access and cannot see internal notes.
11. Denied reply/transfer attempts are checked for absence of unintended mutation.

The browser tests are smoke tests against a local static server with mocked auth. They are not a live production browser acceptance test and do not validate a real signed-in employee session.

## Remaining product-policy decisions

The current RPC behavior is retained pending an explicit product decision:
- Whether ordinary agents should ever claim unassigned tickets.
- Whether ordinary agents should be allowed to transfer/release their own tickets.
- Whether ordinary agents should add internal notes.
- Whether ordinary agents should resolve/close tickets.

These are policy choices, not failures in the current regression run. If changed, update backend authorization, UI affordances, and regression tests together.

## Release gates still open

- The candidate migration `supabase/migrations/20261229100000_enforce_current_support_department_access.sql` has **not** been applied to production.
- PR #79 remains Draft and open; it has not been merged.
- No live signed-in browser acceptance test has been run; CI uses a disposable PostgreSQL fixture and mocked browser authentication.
- No production test users or support cases have been created.
- Before release, perform a final review of migration ownership/search-path/execute grants and compare the full migration against the current live RPC definitions.
- After an approved deployment, verify with controlled non-production identities and confirm support staff permissions through the UI.

Do not apply the migration to production or merge PR #79 until the release gates and product-policy decisions are reviewed and explicitly approved.

## Follow-up implementation — 2026-12-29

- Added an owner-only «إدارة موظفي المنصة» module to `supervisor.html`.
- The module uses the existing owner-gated RPCs `admin_list_platform_staff` and `admin_set_platform_staff`; it does not create Auth users or collect passwords.
- The owner supplies the UUID of an already-registered Auth account, chooses only allowlisted permissions, and sets active/inactive state.
- Support department scopes are saved through `support_set_agent_departments`. The edit flow reloads current active support-agent scopes before preselecting departments.
- Added Playwright checks for owner access, saving a support permission/scope, and denying the staff console to non-owner support managers.
- The first browser run after adding these tests exposed a syntax error in the test route mocks. That syntax was corrected in the branch; the expanded browser suite subsequently passed in CI run `52419463819` on commit `e6524aa634a97479de7f1ceb95a24ac811c00b10`.
- The workflow path filters now include `supervisor.html`; a malformed newline in the filter was corrected. The owner-console browser tests are included in the successful expanded Playwright/Chromium run `52419463819`.
- No production RPC or table was modified. No migration was applied to production, no employee was added/disabled, and no PR was merged.


## Owner-approved least-privilege policy and current candidate (2026-12-29)

This section supersedes the earlier "current behavior retained" statements above for the candidate PR #79 only. The owner approved the following target:
- Ordinary agent: assigned/current-department tickets only; public replies only.
- Ordinary agent: no internal-note read/write, no status changes (including reopen), no resolve/close, no claim, no transfer/release.
- Supervisor/manager: retain internal notes, queue oversight, status changes, transfer/release, and team operations.
- Platform owner: manage staff permissions and department scopes.

Candidate implementation:
- `support_reply_case` rejects requester status changes and ordinary-agent internal-note/status changes; an ordinary-agent public reply preserves the current ticket status.
- `support_transfer_case` rejects ordinary-agent transfer/release.
- `support_get_case_messages` returns no internal notes to ordinary agents.
- `support.html` hides supervisor-only controls for ordinary agents and submits public replies with `p_status = null` and `p_is_internal = false`.
- `admin_set_platform_staff_with_departments` saves permissions and support departments atomically; `supervisor.html` uses this single RPC to avoid partial updates.
- Regression tests include positive supervisor actions and negative agent/requester attempts, as well as invalid scope and atomic rollback checks.

CI history after expanding the policy tests exposed and corrected two test-fixture issues:
1. An invalid-scope test did not reset its expected-denial flag and used a permission set that intentionally clears scopes.
2. The atomic permission test removed the ordinary agent's `support.read` permission, but later privacy tests reused that same fixture without restoring it.

Both were corrected in commit `1cf47c1ca32c7f08d772a4c743b90d660cafbbc1`. CI run `52422070603` is the current disposable-database and browser validation for that commit. Its final result has not yet been confirmed at the time of this document update.

All live acceptance and production-release gates remain open. The historical successful CI runs listed earlier validate earlier commits and do not prove the newly approved supervisor-only policy.


## Cross-domain least-privilege regression added
A disposable regression case now provisions a synthetic staff account with `finance.manage` but no `support.read` or `support.manage`. It asserts that the account cannot:
- Read the support queue.
- Read a support case's messages.
- Reply or change ticket status.
- Claim an unassigned support case or transfer/release an assigned case.
- Cause a message insert or ticket status mutation through a denied request.

This verifies that an unrelated high-privilege finance permission does not imply support access. It does not establish that the finance RPC surface is fully audited; that remains a separate review item. The new case was added to `supabase/tests/support-department-access-regression.sql` and expanded to include claim and transfer/release denial; latest CI is pending on commit `f994551caa9825200df003b7f5ed98dbc7fc1644`.
