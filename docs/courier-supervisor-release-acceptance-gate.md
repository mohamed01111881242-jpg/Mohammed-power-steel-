# Maaref Courier & Supervisor Release Acceptance Gate

**Branch:** `feature/maaref-commercial-platform`  
**Status:** Test plan only — no production approval  
**Last reviewed:** 2026-12-20

## Current build state

- A dedicated courier role was added to the commercial APK build matrix:
  - Entry page: `courier.html`
  - Android application ID: `com.maaref.courier`
  - Expected preview asset: `maaref-courier.apk`
- The existing bus/transport driver remains separate:
  - Entry page: `commercial-driver-app.html`
  - Android application ID: `com.maaref.driver`
- Supervisor UI exists at `supervisor.html`, but is deliberately excluded from the public role APK release. Do not add it to public release assets.
- The build run associated with the courier change must finish successfully and its release assets must be inspected before calling the courier APK available.
- **Verified build:** GitHub Actions run `50659698472` completed with `success` on 2026-12-20.
- **Verified release asset:** `maaref-courier.apk`, 6,004,415 bytes, SHA-256 `820461d07afbc37be51570db48181b393bfac81ee1630258e353e16de93656be`.
- **Configured Android application ID:** `com.maaref.courier` in the build matrix. The binary manifest still requires device/tooling inspection; the build matrix alone is not an independent package inspection.
- Current APK workflow produces debug builds. They are not signed production releases.

## Courier acceptance tests

### Package and launch
- [ ] APK installs on a supported Android test device.
- [ ] Installed package ID is exactly `com.maaref.courier`.
- [ ] App launches into the courier page, not the customer or bus-driver page.
- [ ] App data and login state are isolated from other role packages.

### Authentication and membership
- [ ] Existing courier can sign in with a confirmed account.
- [ ] Invalid credentials are rejected.
- [ ] Registration rejects malformed or invalid invitation codes.
- [ ] A valid invitation is checked and membership is granted only by the trusted backend flow.
- [ ] A signed-in account with no company membership sees only the explicitly permitted independent/freelance courier workflow.
- [ ] A company courier sees only their authorized company and assignments.
- [ ] Switching companies cannot expose another company's tasks, customers, locations, support tickets, or earnings.
- [ ] Sign-out clears the authenticated workspace and a subsequent account cannot inherit the previous account's data.

### Delivery workflow
- [ ] Courier availability is persisted server-side and reflects the current account.
- [ ] New offers appear only for eligible couriers.
- [ ] Accept/reject is enforced atomically by the backend; two couriers cannot both win the same assignment.
- [ ] Pickup and drop-off details are revealed according to the approved assignment state.
- [ ] Status transitions, proof of delivery, and offline queue synchronization survive app restart without duplicate completion.
- [ ] GPS permission denial, approximate location, lost connectivity, and revoked permission are handled safely.
- [ ] Support and SOS actions are associated with the authenticated courier and correct tenant.

### Notifications
- [ ] Android notification permission is requested at an appropriate time.
- [ ] Local notification test works while the app is foregrounded.
- [ ] FCM token is obtained on a real Android device.
- [ ] Token is securely registered to the authenticated user, device, role, and tenant on the backend.
- [ ] Background and terminated-app delivery is tested; tapping a notification opens only an authorized destination.
- [ ] Logout/account switching invalidates or reassigns device-token ownership safely.

**Known integration gate:** the current FCM bridge emits the device token to the web layer, but a verified backend token-registration flow has not yet been established. A visible token or a successful build is not proof of push delivery.

## Supervisor acceptance tests (internal only)

- [ ] Build and distribute separately as a restricted internal app only after approval.
- [ ] Package ID, signing identity, and release channel are distinct from public role apps.
- [ ] Unapproved accounts remain in pending state and cannot see operational modules.
- [ ] Inactive accounts are blocked.
- [ ] Active staff see only modules granted by server-side permissions.
- [ ] Owner access is verified against the authoritative backend role, not local storage or client-side flags.
- [ ] Direct RPC calls are denied when the caller lacks the required permission.
- [ ] No supervisor APK or private admin download is published in the public release.

## Release blockers

1. Successful workflow completion and verification of all expected APK assets.
2. Real-device install and launch tests for the courier package.
3. Backend tenant isolation and membership enforcement verified with at least two test tenants.
4. End-to-end FCM registration and background delivery verified on Android.
5. Internal supervisor distribution and permission tests completed separately.
6. Production signing, versioning, secure secret handling, and release approval completed.

## Scope and safety

This document is a test gate only. It does not authorize database migrations, RLS/grant changes, production credential changes, live dispatch, or production distribution. Do not merge this development branch into `main` without separate approval.


## Independent artifact audit — 2026-12-20

### Verified from GitHub release metadata
- Preview release tag: `maaref-commercial-role-apks-preview`.
- Courier asset is present and uploaded as `maaref-courier.apk`.
- Asset size reported by GitHub: 6,004,415 bytes.
- GitHub asset digest: `sha256:820461d07afbc37be51570db48181b393bfac81ee1630258e353e16de93656be`.
- The matching Actions run `50659698472` completed with conclusion `success`.
- The public release asset list contains the seven previously built roles plus courier; it does not contain a supervisor APK.
- The workflow matrix configures courier as `com.maaref.courier`, but this is configuration evidence only.

### Not independently verified yet
- The APK binary itself was not downloaded and parsed in this audit; therefore its embedded manifest/package ID, signing certificate, min/target SDK, permissions, and contents remain unverified.
- No Android device installation or launch test has been performed.
- No real account sign-in, invitation/membership, tenant-isolation, delivery lifecycle, FCM token registration, foreground/background/terminated push, notification tap-routing, or sound test has been performed.
- The GitHub asset digest is a server-reported release digest; it has not yet been independently recomputed from downloaded bytes.

### Current release decision
**PREVIEW ONLY — NOT APPROVED FOR COMMERCIAL OR CUSTOMER DISTRIBUTION.**

Keep the supervisor application excluded from public release assets. Do not claim courier production readiness until binary inspection, real-device tests, backend membership/tenant isolation checks, FCM end-to-end tests, and production signing have all passed with recorded evidence.

### Next technical gate
Obtain the exact APK bytes in a trusted test environment, independently compute SHA-256, inspect the APK manifest and signing certificate (for example with Android SDK `apkanalyzer` / `aapt` and `apksigner`), then execute and record the device test checklist above. No database, RLS, grant, Firebase credential, or production-distribution changes are authorized by this test plan.
