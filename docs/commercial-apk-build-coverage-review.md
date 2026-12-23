# Android APK Build Coverage Review

**Date:** 20 December 2026  
**Verified workflow:** [Build Maaref Commercial Role APKs](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/50658934904)  
**Result:** success; seven debug-preview APK artifacts were uploaded and attached to the preview release.  
**Important:** successful compilation is not physical-device, authentication, FCM, tenant-isolation, or production-signing acceptance.

## Verified release assets

| APK asset | Build entry / role | Package ID |
|---|---|---|
| maaref-customer.apk | Customer | com.maaref.commercial.customer |
| maaref-player.apk | Sports preview | com.maaref.commercial.player |
| maaref-facility.apk | Legacy facility transition | com.maaref.commercial.facility |
| maaref-restaurant.apk | Legacy restaurant transition | com.maaref.commercial.restaurant |
| maaref-provider.apk | Legacy provider transition | com.maaref.commercial.provider |
| maaref-work.apk | Work | com.maaref.commercial.work |
| maaref-driver.apk | Driver | com.maaref.driver |

## Coverage gaps against the approved six app families

The approved family architecture is Customer, Work, Sports, Courier, Driver, and Admin. The current successful workflow builds Customer, Sports/Player, Work, Driver, and three legacy transition packages. It does **not** build the approved Maaref Courier family (`com.maaref.courier`) or Maaref Admin family (`com.maaref.supervisor`).

This is a release-coverage gap, not a failed build. Do not describe the current seven APKs as the complete six-family delivery.

## Required next build corrections

1. Add a dedicated Courier APK entry using the approved courier package ID and courier app entry page.
2. Add the Admin/Supervisor APK entry only for the authorized internal staff experience; do not expose it as a public customer download.
3. Keep Facility, Restaurant, and Provider transition packages until Work role parity and real tenant/role routing are verified. Do not remove them early.
4. Verify the Sports package contains the agreed player, parent, coach, team manager, organizer, scout, academy, and club role experiences, with server-side authorization.
5. Add a release manifest listing package ID, version, source commit SHA, build type, and SHA-256 for every artifact.
6. Separate preview/debug builds from signed production builds. Production signing credentials must remain in protected CI secrets and must never be committed.
7. Install each APK on physical Android devices and test login, tenant resolution, background/terminated FCM, notification taps, logout, and role-specific deep links.

## Download

The current artifacts are preview/debug builds for controlled testing only. They must not be treated as production-ready apps.

[Open the preview APK release](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/releases/tag/maaref-commercial-role-apks-preview)
