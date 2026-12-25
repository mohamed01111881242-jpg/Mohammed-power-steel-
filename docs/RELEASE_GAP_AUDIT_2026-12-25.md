# Maaref release-gap audit — 2026-12-25

Scope: repository and workflow inspection on `reconcile/main-dev-safety-2026-12-24`.
This is a static release-readiness audit. It does not authorize production writes, a merge to `main`, a Pages deployment, an Edge Function deployment, or a public launch.

## Verified CI evidence

- Isolated Supabase Auth/RLS workflow run `51829264615`: completed successfully. It covers signup/password login, anonymous admin denial, and isolation of its dedicated fixture rows. It is not a full policy audit of the platform schema.
- Disposable PostgreSQL migration replay run `51828246317`: completed successfully. It replays the migration chain with CI-only bootstrap objects. It is not a production migration and does not prove production write readiness.
- Food-order atomic-v2 proposal checks run `51800322761`: completed successfully. The workflow name and proposal scope mean this is not evidence that the feature is enabled for production tenants.

## Blocking gaps found in repository/workflow review

### 1. Backup workflow is not yet an accepted disaster-recovery proof

File: `.github/workflows/encrypted-external-backup-restore.yml`

- Manual-only; requires six repository secrets and a configured private S3-compatible bucket.
- No successful execution/restore rehearsal has been verified.
- The workflow itself documents exclusions: binary Storage objects, Edge Function runtime/deployments and secrets, Vault secrets, Auth/provider/SMTP configuration, custom domains/JWT/API keys, and cron job reactivation.
- The restore path must be validated against a real fresh Supabase local stack before treating it as green. In particular, verify that the dump actually contains Auth users and Storage metadata/data expected by the source-count comparison, and that Supabase-managed auth/storage schemas are not incorrectly recreated over the local stack.
- Do not run this against production as a restore target. Source connection is read-only export; restore target must remain disposable.

### 2. Notifications require operational setup and device proof

File: `docs/NOTIFICATIONS_SETUP.md`

- VAPID secrets must be configured in Supabase Edge Function secrets.
- The dispatcher schedule and Vault values must be checked.
- Real Android background delivery has not been proven.
- WhatsApp is optional and requires Meta credentials, an approved template, and explicit user consent. Do not make it a launch dependency.

### 3. Android workflows prove builds, not installed-app behavior

Files: `.github/workflows/build-android-apk.yml`, `.github/workflows/build-courier-apk.yml`

- CI APK build/signing checks do not prove installation, login, camera QR scanning, location permission behavior, background task reliability, or notification delivery on a physical device.
- Courier background location and task-alert service code exists, but must be exercised on real Android versions and tested for permission denial, battery restrictions, process restart, logout, and token expiry.
- A signed release build requires signing secrets. Do not publish a release artifact as a production app without device acceptance.

### 4. Deployment workflows have explicit production impact

Files: `.github/workflows/deploy-pages.yml`, `.github/workflows/deploy-supabase-functions.yml`

- Pages deploys from `main` and also checks out named integration/release branches. It publishes a public site; do not dispatch it as a test.
- Edge Function deployment targets project `llkxjglbxxsrhagjfhqx`. It is gated by a typed confirmation or a special commit message. Do not trigger it without a separate release approval.
- Keep the current work on the development branch. No deployment or production mutation is included in this audit.

### 5. Production database security review remains incomplete

Prior Supabase advisor evidence includes many SECURITY DEFINER functions and permissive-policy/index findings. Linter findings are review signals, not proof of vulnerabilities. Each exposed RPC must be checked for:
- explicit EXECUTE grants by role;
- authentication and tenant/organization ownership checks;
- fixed safe search_path and fully qualified object references;
- input validation and least-privilege behavior;
- positive and negative tests for anon, tenant A, tenant B, staff, and platform admin.

Do not bulk-revoke SECURITY DEFINER functions or drop indexes/policies based only on advisor warnings.

### 6. End-to-end product acceptance is still needed

Run separate test identities through:
- restaurant onboarding, branch creation, menu/category/item/add-on edits, public storefront and QR;
- customer food order, duplicate-submit/concurrency behavior, restaurant acceptance, courier assignment, delivery status and completion;
- booking availability, reservation, cancellation/refund or payment-free state transitions;
- owner dashboard, reseller/tenant isolation, audit trail, finance and support;
- all remaining sector templates to ensure the launch focus does not remove other Maaref activities.

Record evidence per journey: environment, test account role, exact action, expected result, observed result, and run/artifact reference.

## Safe next actions that do not require owner credentials

1. Expand isolated test coverage for real tenant-scoped RPCs and negative access cases, using only disposable local fixtures.
2. Review and repair CI-only bootstrap drift against original migration history; never substitute bootstrap stubs for production migration source.
3. Add static checks for JavaScript syntax, required app entrypoints/assets, and deployment branch guards.
4. Rework backup rehearsal only after verifying Supabase dump/restore semantics locally; keep it manual and never restore to production.
5. Produce a per-module acceptance matrix and preserve all sector code while prioritizing menu/restaurant/delivery for first commercial release.

## Release decision

**Not approved for full commercial launch yet.** The isolated Auth/RLS and migration-replay checks are green, but backup recovery, production RPC authorization review, operational notification setup, real-device Android tests, and end-to-end acceptance remain open.
