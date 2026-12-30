# Commercial Admin Deep Audit — 2026-12-30

Scope: read-only inspection of Supabase project `al-maaref-platform` and the commercial admin preview. No database writes, migrations, RPC mutations, production aliases, or credential changes were performed.

## Verified directory contract

`public.commercial_owner_admin_directory()` returns JSONB with four top-level arrays:
- `products`: product_id, code, name, description, lifecycle_status, active_licenses, all_licenses.
- `direct_companies`: tenant_id, display_name, status, contact_email, contact_phone, mapped_organization_id, created_at, licenses[].
- `reseller_companies`: same tenant fields plus reseller_id, reseller_name, reseller_status, licenses[].
- `resellers`: reseller_id, legal_name, status, collection_mode, contract_starts_at, contract_ends_at, company_count.

Each nested license has license_id, product_id, product_code, product_name, product_status, plan_id, plan_name, license_status, starts_at, ends_at, grace_ends_at, purchased_price, currency, collection_mode_snapshot.

The current preview's four top-level collection names match the verified RPC contract. Its company counts correctly use nested licenses arrays. It does not yet expose license details, plans, entitlements, financial terms, or audit history.

## Function-body review

Reviewed definitions for the directory, product-plan create/update, plan entitlement, reseller create/status/contract/collection/financial terms, and reseller grant/replace/revoke functions.

Positive controls:
- All reviewed owner mutations call `private.is_platform_admin()` and reject non-owner access.
- Functions use an empty search_path.
- Inputs have validation for status, currency, price, date windows, limits and entitlement formats.
- Several sensitive reseller lifecycle and grant mutations append `commercial.audit_log` entries.

Gaps requiring a deliberate DB change (not applied):
1. `commercial_owner_create_product_plan` does not write an audit row explicitly in its body, but the `commercial_plans_audit` AFTER INSERT/UPDATE/DELETE trigger calls `commercial.capture_audit_event()`. The plan creation audit path therefore exists via trigger.
2. `commercial_owner_create_reseller` has no matching audit trigger shown in the inspected trigger inventory and no explicit audit insert in its body. Audit coverage for reseller creation remains a gap to review.
3. Two overloads of `commercial_owner_revoke_reseller_product_grant` exist. The one-argument overload updates revoked_at without revoked_by, reason, or explicit audit fields; the two-argument overload records those fields. Both are covered by the `commercial_reseller_grants_audit` AFTER UPDATE trigger, but the overloads still produce inconsistent metadata and should be reconciled after dependency review.
4. `commercial_owner_set_reseller_financial_terms` writes current terms without explicit audit_log insertion, but the `commercial_reseller_financial_terms_history` AFTER INSERT/UPDATE trigger calls `commercial.capture_reseller_financial_terms_history()`. Verify that history table captures actor and before/after values before considering a change.

## ACL snapshot

For the enumerated `commercial_owner_*` functions:
- `anon` EXECUTE was false for all inspected overloads.
- `authenticated` EXECUTE was true for most, with the exception `commercial_owner_issue_invoice(uuid,numeric,timestamptz)` (false). The period-based invoice function was executable by authenticated.
- EXECUTE alone does not grant owner authority; reviewed bodies include owner checks. A real JWT owner/non-owner test was not performed.

## Security advisor snapshot

The Supabase security advisor returned:
- 74 `rls_enabled_no_policy` informational findings across commercial/private/public schemas. RLS with no policies is restrictive by default for direct client table access, but this must be interpreted alongside grants, SECURITY DEFINER RPCs, and intended server-only access. Do not add blanket policies.
- 1 warning: `pg_net` extension installed in public schema.
- multiple SECURITY DEFINER functions in public executable by authenticated, flagged for manual review; this is not proof of exploitability. Each function body must be checked for authorization and scope checks.
- leaked-password protection disabled warning.

No advisor findings were automatically remediated because broad revokes, schema moves, or policy additions could break production flows.

## Deployment

Existing Vercel deployment `dpl_CP1YSRSTTgDY31PM9KSQjibnZA7t` is READY and has no aliases; it is a preview deployment. This does not prove successful browser login or owner/non-owner access.

## Acceptance blockers

- No authorized owner login test or non-owner denial test.
- No real JWT integration tests.
- No isolated staging database available/confirmed for mutation tests.
- No write RPCs have been invoked.
- No end-to-end commercial lifecycle test (product → plan → direct company/reseller → license → invoice/settlement).
- No remediation of advisor warnings.
- The commercial owner workspace is wired to product/plan/reseller/grant/finance RPCs. The current release candidate adds direct-company and reseller-company registry panels backed by `commercial_owner_admin_directory()`, including nested license state, plan, purchased-price snapshot, collection mode, and term dates. It also adds direct-company creation (pending status), owner-controlled company activation/suspension/closure, license issuance, and license status/date updates. A new candidate migration blocks trial/active licenses until the company itself is active. These actions remain WIRED-UNVERIFIED until an authorized owner JWT completes real end-to-end tests; do not label them LIVE-VERIFIED.

## Broader SECURITY DEFINER review (public schema)

A second inventory inspected public-schema SECURITY DEFINER routines executable by anon or authenticated:
- No anon EXECUTE was found for the inspected admin/business functions except the intentionally public `commercial_public_tenant_storefront(text,text)`.
- The public storefront function accepts exactly one public slug or verified host and filters to active tenants, enabled public branding, active eligible licenses and listed restaurants/menu items. Its public execution is expected for a storefront, but it should remain a narrow data projection and be regression-tested against unpublished/expired tenant data.
- Functions that did not contain the initial marker set (`auth.uid()`, `is_platform_admin`, `admin_check_platform_permission`, `is_organization_member`) were manually sampled. Several use alternative guards: `private.has_platform_permission(...)` or `private.has_org_role(...)`. Therefore, absence of the first marker set is not evidence of missing authorization.

## Constraint and audit-trigger verification

- `commercial.product_plans` has a unique constraint on `(product_id, code)`, a restrictive product FK, checks for currency format, billing period, nonnegative price, plan name length, and JSON object terms. Duplicate plan codes are prevented at the database constraint level.
- `commercial_plans_audit` covers INSERT/UPDATE/DELETE on product_plans.
- `commercial_reseller_grants_audit` covers INSERT/UPDATE/DELETE on reseller_product_grants. The two revoke overloads remain inconsistent in metadata even though updates are trigger-audited.
- `commercial_reseller_financial_terms_history` captures INSERT/UPDATE history through a dedicated trigger. The function body itself does not explicitly insert into audit_log; history trigger is the active mechanism.
- No schema changes were applied.

## Notification RPC and public storefront deep review

Reviewed complete definitions for `admin_list_notification_batches()`, `admin_search_notification_recipients(text)`, `admin_send_platform_notification(text,uuid,text,text,text,text,text[])`, and `commercial_public_tenant_storefront(text,text)`.

### Confirmed protections
- All three admin notification RPCs use an empty search_path and call `private.has_platform_permission('reports.read')` before accessing data or creating notifications.
- The permission helper checks either platform-admin status or an active `platform_admin_staff` row whose permissions array contains the requested permission. No staff permission values were present in the inspected live table at audit time, so actual staff role behavior remains untested.
- The notification RPCs were granted to authenticated, not anon, in the inspected routine ACL snapshot.
- Recipient search requires at least two characters and caps results at 40.
- Send RPC validates target type, title/body lengths, sector, channel names, and restricts target paths to in-app relative paths.
- WhatsApp jobs are only queued when the user's preference enables WhatsApp, consent timestamp exists, and a WhatsApp phone is present. Push jobs are queued only for users with push enabled.
- The storefront requires exactly one slug or host; custom host lookup requires verified domain status. It filters tenant status, public branding, eligible license dates/status/entitlement, listed restaurant organizations, and available menu items.

### Issues / decisions before production use
1. **Permission separation:** `admin_search_notification_recipients` returns user email and phone, and `admin_send_platform_notification` creates outbound notifications, but both currently authorize using `reports.read`. This combines reporting/read access with access to contact details and the ability to send. Define distinct permissions (for example recipient-directory access and notification-send) and verify the staff permission assignment UI before changing the RPC guards. This is a confirmed least-privilege design concern, not proof that an unauthorized user currently has access.
2. **Recipient privacy:** the recipient search returns direct identifiers (email/phone). Its result should be masked or minimized for roles that only need to select a recipient, and every caller must be tested against a real staff JWT.
3. **Target semantics:** the `all` target excludes platform admins and currently active staff, but the query does not explicitly exclude suspended/banned auth users. Confirm whether that is intended before modifying the recipient selection.
4. **Batch history:** batch listing groups notifications by payload batch_id and caps at 30 newest batches. Validate that counts remain correct with multiple jobs per notification and partial channel failures; no data-changing test was run.
5. **Public storefront contract:** the public JSON includes tenant brand fields and restaurant name/description/city/phone plus available menu item descriptions, prices, images, options and add-ons. Treat all of those fields as intentionally public content. Confirm that tenant onboarding explicitly warns owners that listed restaurant phone/menu content is public. Regression tests should prove that unlisted restaurants, unavailable items, expired licenses, unverified hosts and disabled branding never appear.

### Remaining verification
- No authenticated JWT calls were run for owner, staff with reports.read, staff without reports.read, or ordinary user.
- No notification was sent and no notification/job rows were inserted.
- No public storefront request was executed with positive and negative test fixtures.
- No production permission or function definition was changed.

- A clean replay exposed that the hosted commercial owner directory and company/license lifecycle RPCs were not reproducibly represented in the migration chain. Candidate migration `20261230235970_restore_commercial_owner_company_admin_rpcs.sql` now restores the owner-gated functions and grants, followed by `20261230235980_require_active_tenant_for_live_license.sql` for the active-tenant issuance guard. The disposable runtime replay is being rerun; production remains untouched.


## Release blocker — missing commercial migration source history (2026-12-30)
- Production migration history contains 420 applied migration records, including 33 `commercial_*`/commercial support migrations dated 2026-12-19.
- The release branch contains no matching commercial foundation migration SQL files. Production currently has the schema and RPCs, but the repository cannot recreate them from an empty database.
- A disposable full replay failed at `20261230235970_restore_commercial_owner_company_admin_rpcs.sql` with `schema commercial does not exist`. The candidate owner-RPC and license-guard migrations and their runtime test were removed rather than masking the missing foundation or guessing its DDL.
- This is a release-blocking migration-history drift. Recover the exact original 33 commercial migration SQL files from the source of truth (backup/repository history/authorized export), restore them in their original dependency order, then replay from an empty disposable Supabase instance. Do not apply a reconstructed guess to production.
- Commercial admin UI work remains frontend-wired but backend lifecycle changes are not replay-verified. Production was only queried read-only; no production rows or schema were changed.

- Additional migration hygiene: two duplicate timestamp prefixes in the release branch were corrected by assigning unique adjacent versions (`20261206023001` and `20261206030001`) while preserving lexical order and file count. The full disposable replay must confirm the corrected chain.
