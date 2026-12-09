# معارف — Mobile-first product and Android delivery checkpoint
Date: 2026-12-09
Branch: `feature/maaref-ai-workforce-free`

## Product direction
The Android application and mobile browser/PWA are the primary user experience. Desktop web is a responsive companion, not the design baseline.

## Completed in this branch
- Replaced the old `app.html` iframe wrapper with a mobile-first application home.
- Added large touch-friendly entry tiles for the customer marketplace, bus booking, provider portal, courier portal, city services, and customer support/my requests.
- Added device safe-area spacing, mobile bottom navigation, responsive card layout, and online/offline status.
- Changed the PWA manifest start URL to `./app.html`.
- Changed legacy `mobile-home.html` to redirect to the unified application home.
- Updated the main Capacitor Android build to use `app.html` as `www/index.html`.
- Main Android build now bundles all root HTML/JS/manifest files and icons, instead of only a small subset of pages.
- Updated the courier Android build to include the full local runtime assets used by `courier.html`, including the service worker, notification scripts, manifest, and icons.
- Both Android APK workflows now run on the feature branch as well as main.
- Updated the service worker to cache same-origin static scripts/styles/images/fonts after first use while keeping HTML navigation network-first. API/auth/RPC/dynamic fetch requests are not cached.
- Bumped the service worker cache version to invalidate older cached shell/assets.
- Added automated mobile app contract checks to prevent the native Android entry and PWA entry from drifting apart.

## Existing product interfaces retained
- Customer marketplace: `customer.html`, with its own mobile bottom navigation.
- Provider/company workspace: `provider.html`, with responsive navigation.
- Courier workspace: `courier.html`, with its task/map/support navigation and a separate Android package `com.maaref.courier`.
- Bus booking: `bus.html`.
- City services: `obour.html`.

## Validation and release gates
- GitHub Actions checks JavaScript syntax, local navigation, PWA shell, mobile app contract, and existing business/session/security contracts.
- Android APK workflows produced installable **debug** APK artifacts on 2026-12-09:
  - Main app artifact: `maaref-android-apk`, about 4.11 MB, workflow run [48346244805](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/48346244805).
  - Courier artifact: `maaref-courier-android-apk`, about 4.19 MB, workflow run [48346245051](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/48346245051).
  - Both artifacts are temporary GitHub Actions artifacts, not public permanent downloads, and expire on 2026-12-23.
- These are installable **debug** APKs, not signed production release builds. They were built successfully in CI but have not been installed or tested on a physical phone.
- A physical Android test is still required for sign-in/session persistence, geolocation permissions, map rendering, offline startup, notification permission, and the customer-to-provider-to-courier/bus flows.
- Native Android push for the main customer/provider app still needs a proper Firebase/FCM project configuration and device test; browser Push API support inside a Capacitor WebView must not be assumed.
- Courier native foreground GPS and task-alert service must be tested on a real device under screen-off/background conditions and battery optimization settings.
- Production database migration drift and notification dispatcher Vault configuration remain separate release blockers.

## Non-negotiable quality gates
1. One canonical mobile entry point for the Android app and PWA.
2. No iframe-wrapped primary screens in the Android app.
3. Large touch targets, RTL layout, Arabic-first copy, and safe-area handling.
4. Do not cache Supabase API/auth/RPC responses in the service worker.
5. No production deployment or APK release claim without green CI, successful artifact upload, and physical-device verification.

## Latest automated verification
- Full validation workflow run [48346864160](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/48346864160) completed successfully on branch head `7b2916ef29fb665482bd303cd7f23114fb8005fe`.
- The run passed JavaScript syntax, PWA, mobile app bundle, reminder scheduler, navigation/assets, schema/session, marketplace, restaurant, and Edge Function type/safety checks.
- The successful main and courier debug APK artifacts were built from commit `12dcc21359b12951398fcb49f001f50f79545b77`; later commits in this checkpoint add CI contracts and documentation, not changes to the APK runtime bundle.
