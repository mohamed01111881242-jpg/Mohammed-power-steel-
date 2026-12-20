# Sports GPS Implementation Audit

**Review date:** 20 December 2026  
**Branch reviewed:** `feature/maaref-commercial-platform`  
**Reviewed head:** `f45c6913d4c39997f43a69ff626ccd673fbac78b`  
**Scope:** facility app GPS capture/persistence and player app directions to a verified facility.

## Decision

**GPS facility-to-player flow is not implemented in the inspected application code.** The GPS schema and integration/acceptance documents are specifications only. Do not mark the sports GPS feature complete or use it as a pilot release gate pass.

## Repository and Android build structure

- The reviewed branch tree contains no checked-in native Android project sources such as `AndroidManifest.xml`, Kotlin/Java source, or Gradle app module files.
- `.github/workflows/build-commercial-role-apks.yml` creates a fresh Capacitor Android project during CI for each role, copies the role HTML/JS bundle, injects notification bridge scripts, adds only notification/vibration manifest permissions, then runs `npx cap sync android` and `assembleDebug`.
- The workflow includes a facility APK entry (`sports-company-dashboard-preview.html`, package `com.maaref.commercial.facility`) and a player APK entry (`commercial-youth-sports-roles-preview.html`, package `com.maaref.commercial.player`). This confirms build entries, not native GPS implementation or app acceptance.
- The build workflow does not add `ACCESS_FINE_LOCATION` or `ACCESS_COARSE_LOCATION`, nor does it add a native location plugin or native map intent handler.

## Facility app findings

Reviewed `sports-company-dashboard-preview.html` and the sports role preview entry.

- No facility GPS capture flow was found.
- No manual map-pin selection flow for sports facility coordinates was found.
- No submission of facility coordinates to a sports-specific backend endpoint/RPC was found.
- No pending-verification UI or separate authorized verification action was found.
- The sports dashboard contains booking/resource preview logic, but the inspected GPS-related implementation is not present.

## Player app findings

Reviewed `commercial-youth-sports-roles-preview.html`.

- No facility coordinate retrieval/display flow was found.
- No verified-location gate was found.
- No Google Maps directions URL, `geo:` URI, `google.navigation:` URI, or `ACTION_VIEW` route was found.
- No explicit fallback route for devices without Google Maps was found.

## Existing GPS code that is out of scope

`customer.html` has browser `navigator.geolocation` logic for delivery pickup/dropoff selection. That is a customer delivery flow, not the sports facility coordinate registration/verification flow and not player directions. It does not close the sports GPS gap.

## Build and documentation consistency issue

`docs/commercial-apk-build-coverage-review.md` and portions of `commercial-android-build-plan.html` describe older APK workflow coverage. The currently reviewed `build-commercial-role-apks.yml` already contains explicit Work, Driver, and Courier entries in addition to Customer, Player, Facility, Restaurant, and Provider. The older coverage notes should be reconciled separately; they are not evidence of GPS functionality.

## Required implementation sequence

1. Add a real location-capture capability to the facility app: foreground permission request, device GPS capture with accuracy, and manual map-pin fallback.
2. Submit coordinates as pending verification only. Do not let the client set verifier identity/time or mark a location verified.
3. Add a server-authorized verification/correction action using the approved `sports.location.verify` permission contract. Keep database/RLS/RPC changes behind a separately reviewed and explicitly approved migration.
4. Add player-side retrieval of only verified coordinates and a directions link to the exact facility point, with external-map/browser fallback.
5. Add tests for permission denial, poor accuracy, invalid coordinates, unverified facilities, independent facilities, stale location versions, and incorrect facility routing.
6. Build APKs, then test both apps on physical Android devices. Verify foreground permission behavior, exact destination, Google Maps installed/uninstalled, and app lifecycle. A successful CI build is not a substitute.

## Change boundary

This audit changed no application code, database objects, RLS policies, grants, RPCs, tenants, Firebase settings, or secrets. No APK was installed and no physical-device test was performed.
