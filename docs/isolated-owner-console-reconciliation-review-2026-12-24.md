# Isolated owner-console reconciliation review — 2026-12-24

## Candidate
- Branch: `reconcile/main-dev-safety-2026-12-24`
- Base: `main` at `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`
- Candidate changes remain isolated; no merge or deployment.

## File-by-file decision

### 1. `commercial-admin.html` and `commercial-owner.js`
The development versions were carried into the isolated candidate because the inspected development versions contain the main owner-console flows plus additional sections:
- owner sidebar and mobile navigation;
- access-policy review controls;
- plan entitlement management;
- reseller grant edit/replace flow;
- reseller contract edit;
- billing-period-aware invoice creation.

The candidate keeps the main-based deployment workflow untouched. The HTML script reference was bumped from `commercial-owner.js?v=2` to `?v=3` to avoid stale browser cache after a later deployment.

Static integration check:
- 113 HTML IDs found.
- 155 JavaScript element references found.
- 0 statically referenced IDs missing from the HTML.
- The JavaScript references 23 distinct owner RPC names.

Read-only live Supabase verification:
- All 23 referenced RPC names resolve to public functions.
- Each checked routine is SECURITY DEFINER, has an empty search_path, and its function definition contains `private.is_platform_admin()`.
- The candidate's newer invoice call `commercial_owner_issue_invoice_for_period` exists and validates a non-null, ordered billing period, locks the license row, checks tenant/reseller attribution, prevents duplicate non-void invoices for the same period, and writes the invoice plus ledger entry transactionally.
- The development UI replaces the older generic invoice RPC call with the period-aware invoice RPC; the older `commercial_owner_issue_invoice` still exists in the live database but is not called by this candidate.
- The grant-edit UI calls `commercial_owner_replace_reseller_product_grant`, which exists and closes the prior grant then inserts a replacement grant with audit logging.
- The access-policy UI only enables capabilities marked implemented in its local catalog. Restaurant and delivery management capabilities remain disabled in that UI. The server function separately enforces platform-owner identity and an allow-listed capability catalog.

Important limitation:
- RPC existence, SECURITY DEFINER, empty search_path, and platform-owner checks are necessary checks, not a substitute for end-to-end browser tests under a real owner account or full authorization/side-effect tests. Do not treat this candidate as production-approved.

### 2. `.github/workflows/deploy-pages.yml`
Keep the `main` version unchanged in this candidate. It retains:
- root Pages deployment triggered only from `main`;
- checkout of `release/maaref-launch-2026-12-19` into an isolated commercial preview folder;
- removal of `_site/CNAME` until the custom domain is approved;
- commercial preview links in the workflow summary.

Do not replace it with the development version, which omits the commercial release-preview checkout and related summary links. The development commercial preview workflow remains a separate deployment concern and must be reviewed independently before any eventual PR.

### 3. Courier RLS / anonymous RPC audit
The candidate audit preserves the main audit text and appends the additional development findings:
- exact private-function EXECUTE ACL and trigger reachability review;
- 37-function direct dependency closure inventory;
- remaining source gaps and the explicit no-reconstruction/no-production-change decision.

This avoids losing either side's audit evidence.

## Merge-base limitation
The merge-base revision does not contain `commercial-admin.html`, `commercial-owner.js`, or the courier audit file. These files were introduced independently after the merge base, so a normal three-way merge cannot use a shared historical version for them. The candidate uses the more feature-complete development console while retaining the main release workflow and combining the audit histories. This is a deliberate candidate choice, not a completed merge.

## Candidate checks performed
- All 23 referenced owner RPC names found in the live public schema.
- All inspected RPCs SECURITY DEFINER + empty search_path + platform-owner check.
- Static HTML-to-JavaScript ID check: 0 missing references.
- Main deployment workflow preserved byte-for-byte from main at candidate creation.
- Main audit evidence preserved and development follow-up sections appended.

## Still required before approval
1. Run HTML/JS syntax and lint checks against the candidate branch.
2. Run the preview deployment from the candidate branch without changing the production root.
3. Browser test login, dashboard read, reseller create/edit, grant create/replace/revoke, product/plan/entitlement controls, invoice issuance, collection review, and logout using a dedicated test owner/account and test data.
4. Confirm owner-access policies are not enabled for capabilities whose backend consumers have not been independently verified.
5. Keep production write actions and atomic food-order checkout disabled until their separate release gates pass.

No production SQL was executed. All Supabase queries in this review were SELECT-only. No main merge, custom-domain activation, or production deployment was performed.


## Added isolated CI gate
- Added `supabase/tests/owner-console-reconciliation-static.test.mjs`.
- Added `.github/workflows/owner-console-reconciliation-check.yml` with Node 22 syntax, duplicate-ID, JavaScript-to-HTML ID, RPC-count, and main deployment contract checks.
- The workflow is active in GitHub's workflow catalog, but no run is currently returned for the candidate commits. Therefore the test is **queued for verification, not passed**.
- This workflow does not deploy Pages or connect to Supabase.


## Latest candidate commit status (2026-12-24)
- Candidate HEAD at this review: `ea7bd51936f2a4bb5373103df98eb793b66699f0`.
- GitHub compare against `main`: ahead 12, behind 0. The changed-file set is limited to the two owner-console files, this review/audit documentation, the courier audit, and the static test/workflow files.
- Cloudflare check run on this candidate: `Workers Builds: mohammed-power-steel` completed with **failure**. GitHub reports zero annotations and no build log text, only the Cloudflare build link. The build is labelled as the Worker's production build, but this check result alone does not prove a deployment occurred. No attempt was made to retry or alter Cloudflare production configuration.
- The owner-console static GitHub Actions workflow is present and active in the candidate branch, but GitHub returned no workflow run for the candidate commit. It is therefore not counted as passed.
- The static checks have not been run in a browser or under a dedicated test-owner account. Because the owner console exposes real administrative write actions, no live write test was attempted.
- No PR was opened, no merge occurred, no Pages deployment was started, no CNAME was enabled, and no production SQL/write was issued.


## Verification update (2026-12-24, after isolated CI trigger)
- Triggered the owner-console static workflow on the isolated reconciliation branch with commit `a459c1b2f28e3e349a23dea71df8ecb73959a5e8` (a comment-only change to the existing test file; no application behavior changed).
- GitHub Actions run [#3 / 51569503348](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51569503348) completed **success**.
- Verified output: 113 HTML IDs; 155 JavaScript element references; 0 missing IDs; 23 owner RPC names; JavaScript syntax passed; root Pages deployment remains main-only; commercial release preview checkout preserved; unapproved CNAME remains removed from the Pages artifact.
- This is a static wiring/contract check only. It does not establish browser correctness, authorization behavior under a real owner account, successful Cloudflare build, or production readiness.
- The earlier Cloudflare Workers Build failure remains unexplained because the GitHub check provided no log text/annotations and no Cloudflare log connector is available in this session. No production retry/configuration change was made.
- Checkout remains fail-closed. No main merge, PR, Pages deployment, CNAME activation, or production database write was performed.
