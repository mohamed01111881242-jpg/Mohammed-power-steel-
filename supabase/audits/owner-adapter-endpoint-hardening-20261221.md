# Owner adapter endpoint hardening — 2026-12-21

## Change
- Hardened `supabase/owner-preview/owner-read-adapter.mjs` endpoint validation.
- Local endpoints are accepted only over HTTP.
- Explicit isolated `.test` endpoints are accepted only over HTTPS.
- URLs containing embedded username/password credentials are rejected.
- The known production Supabase project and ordinary public endpoints remain rejected.
- Added regression tests for FTP localhost and credential-bearing localhost URLs.

## Commits
- Adapter: `e033f18907e69dbb44ec9a62338886f649082917`
- Tests: `fd52e5962a90e67e989bdbefca5fc7c057ee1524`

## Safety boundary
- No Supabase database was contacted.
- No credentials or environment secrets were added.
- No production schema/data was read or changed.
- No workflow was manually dispatched or rerun.
- No merge to main.

## Verification status
- Regression tests were added but no new completed GitHub Actions run was returned for the test commit at report time.
- This is static/code-level hardening, not a live database or browser integration test.
