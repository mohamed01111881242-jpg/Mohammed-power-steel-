# Maaref Android signed release candidate — 2026-12-24

## Verified build evidence

- Source commit: `63e4ab80e74ac64aacdbf6c3b0a56b28fd8a99a4`
- GitHub Actions run: `51466147452`
- Result: completed successfully.
- Application ID from the generated release manifest: `com.maaref.platform`
- Application name: `المعارف`
- Version: `1.0`
- Build type: `signed-release`
- APK artifact: `app-release.apk`
- SHA-256: `202237bf486f37a99383e5c3d15ff8c9af121065f9ec197a95d559c130f4e1e6`
- Signed release artifact ID: `17717224101`
- The workflow's `apksigner verify --verbose` step completed successfully.
- The signed APK and release manifest were uploaded as a private Actions artifact. The manifest hash was independently compared with the downloaded APK bytes and matched.

## Publication boundary

- The stable public release step was skipped intentionally because this run was a push on the feature branch.
- No merge to `main` occurred.
- The signed APK is a release candidate for controlled installation testing, not approval for customer distribution.

## Remaining acceptance

- Install and launch on a physical Android device.
- Verify package identity, sign-in, role routing, account logout, tenant isolation and notification behavior.
- Verify background/terminated-app push and notification tap routing.
- Complete end-to-end backend order and restaurant workflows before commercial promotion.

## Related preview builds

- Commercial role APK workflow run: `51466147507` — seven role APKs completed successfully and were published to the existing preview release.
- Dedicated courier APK workflow run: `51466147480` — completed successfully.
- These role APKs are debug preview builds and are not substitutes for the signed platform release candidate or physical-device acceptance.
