# Maaref Digital Menu — Security and Release Gap Audit
Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Scope and safety
- Read-only inspection of the Supabase project metadata and function definitions.
- No production data was queried.
- No production schema, grants, policies, Auth settings, or data were changed.
- No merge to main was performed.

## Findings

### 1. Notification sending permission is too broad
Function: `public.admin_send_platform_notification(...)`

The current function body checks:
`private.has_platform_permission('reports.read')`

That is not a send-specific permission. A staff member granted report-reading access could therefore also pass the function's authorization gate and send platform notifications.

Required correction:
- Introduce or use a dedicated permission such as `notifications.send`.
- Keep recipient search and notification batch history behind the appropriate read permission.
- Add regression tests proving a reports-only staff member cannot send, while an explicitly authorized notification operator can.
- Do not apply this correction until the canonical permission catalog and replayable migration history are verified.

### 2. Anonymous EXECUTE grants on admin SECURITY DEFINER RPCs
The database advisor reports anonymous EXECUTE access on:
- `admin_list_notification_batches()`
- `admin_search_notification_recipients(text)`
- `admin_send_platform_notification(...)`

Each inspected function checks `private.has_platform_permission('reports.read')`, and that helper resolves platform-admin/staff authorization from the authenticated identity. This is a meaningful in-function guard, so the advisor finding alone does not prove anonymous data access or notification sending is possible.

Defense-in-depth correction:
- Revoke EXECUTE from `anon` on these admin RPCs.
- Preserve authenticated execution only where the function's internal permission check is retained.
- Add a test confirming anonymous calls are denied and authorized staff calls behave as intended.

### 3. Public storefront RPC is intentionally callable anonymously
Function: `commercial_public_tenant_storefront(text,text)`

Anonymous access is required for public customer menus. The inspected function limits results to active tenants with public publication enabled, active/listed restaurant branches, available menu items, and valid menu entitlements. Do not revoke anonymous access without replacing the public storefront read path.

### 4. Leaked-password protection is disabled
Supabase Auth's leaked-password protection is currently disabled according to the project advisor. Enable it through the Auth security settings after confirming the expected user experience. No Auth setting was changed during this audit.

### 5. Broader SECURITY DEFINER advisor findings need a controlled review
The advisor reports a large set of SECURITY DEFINER functions callable by authenticated users. This is not proof that every function is exploitable: each function must be reviewed for explicit role/tenant authorization, safe search_path, and data exposure. Prioritize administrative, courier, food-order, and tenant-management RPCs. Do not blanket-revoke grants without checking application dependencies.

### 6. Food checkout still needs server-side atomicity and idempotency
The current browser-side pending-order marker prevents common duplicate submissions after the request ID reaches the browser. It cannot close the network-failure window where the database inserts the request but the browser never receives the response.

Required correction:
- One server-side transaction must create the request, order items, and delivery handoff.
- Accept a client-generated idempotency key with a unique constraint scoped to the customer/session.
- Return the same request ID for a retry with the same key.
- Test partial failure, timeout-after-commit, retry, and concurrent duplicate submissions in an isolated PostgreSQL/RLS environment.

The current migration replay preflight is not reliable enough to create or apply this database change safely.

## Release evidence
- JavaScript validation workflow: success.
- Isolated commercial preview build and deploy workflow: success.
- Commercial role APK build workflow: success.
- Eight APKs were uploaded to the preview release and the artifact ZIP was inspected. Each APK contains an Android manifest and DEX bytecode.
- These checks do not replace installation, sign-in, tenant-isolation, background-notification, sound, and real-device testing.

## Release gate
Do not describe the digital menu or role APKs as production-ready until:
1. Notification permission mismatch and anonymous admin grants are corrected and regression-tested.
2. Food checkout is atomic and idempotent on the server.
3. Branch permissions and tenant isolation pass isolated RLS tests.
4. Public storefront, QR scan, and menu ordering are tested end-to-end.
5. APKs install and pass sign-in, membership, push/background, and sound checks on a real Android device.
