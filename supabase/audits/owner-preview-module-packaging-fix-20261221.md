# Owner preview module packaging fix — 2026-12-21

## Defect found

The owner command-center HTML imports:
`./supabase/owner-preview/owner-read-ui-bridge.mjs`.

The Pages preview workflow intentionally excludes the entire `supabase` directory when syncing the commercial branch into `_site/preview-commercial`. This meant the HTML could be published while its browser modules were omitted, leaving the read-only panel unable to initialize.

## Fix

Updated `.github/workflows/deploy-commercial-support-preview.yml` to copy only the two reviewed browser modules into the isolated preview artifact:
- `owner-read-adapter.mjs`
- `owner-read-ui-bridge.mjs`

The rest of the Supabase directory remains excluded from the Pages artifact.

## Regression test

Extended `supabase/owner-preview/owner-read-ui-bridge.test.mjs` to assert:
- the owner HTML imports the expected module path;
- the deployment workflow copies the adapter to the matching artifact path;
- the deployment workflow copies the UI bridge to the matching artifact path.

Test workflow run `50790979023` was queued at report creation. Deployment workflow run `50790925496` was also queued; neither is claimed successful here.

## Safety and scope

No production database or data was accessed. No production schema, migration, credentials, or secrets were changed. No main merge or manual workflow dispatch occurred. The preview remains read-only and requires a separately supplied isolated authenticated Supabase client. This packaging fix does not create a local database or prove live RPC execution.
