# Digital Menu Public Access — Isolated PostgreSQL Contract Test

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Test commit: `ac27339d3fb0a8a1481babc8f9303f445ec30c74`

## What was added

- `supabase/tests/digital-menu-public-access-rls-contract.sql`: a disposable PostgreSQL fixture that creates minimal tables with the verified public/commercial column contract, installs a proposed SECURITY DEFINER RLS predicate and exercises anonymous SELECT under a real PostgreSQL role with RLS enabled.
- `.github/workflows/test-menu-public-access-isolated.yml`: a separate GitHub Actions workflow using a temporary `postgres:17` service. It does not run the global migration replay preflight and does not connect to Supabase.

## Cases covered

- Standalone listed restaurant is visible.
- Valid published/licensed commercial restaurant is visible even if the legacy directory listing flag is false.
- Unpublished tenant, expired license, suspended tenant, inactive tenant link, inactive branch, unavailable item, and unlisted standalone restaurant are denied.
- An inactive commercial relationship does not fall through to standalone public visibility.
- A branch requires an active parent restaurant link.
- If multiple tenant relationships exist, one complete valid active/published relationship is sufficient.

## Important boundary

This is a **contract/model test**, not yet an integration test against the full repository schema or the live Supabase RLS policy. It deliberately uses disposable fixture tables and a proposed predicate because the full historical migration replay remains blocked by unrelated missing source history. The test result proves only that the proposed access rule behaves as specified in PostgreSQL; it does not prove the live production policy has changed.

The repository already contains `20261223120000_commercial_public_menu_unit_visibility_fix.sql`, which adjusts commercial tenant RPCs to recognize commercial restaurant units stored as `account_type='company'` and removes the legacy `is_listed` requirement from those RPCs. That migration does **not** replace the direct anonymous SELECT policy on `public.restaurant_menu_items`; the separate table-policy mismatch remains to be remediated.

## Execution

Workflow run: [Isolated digital menu public access contract](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51308539947)

The first workflow run successfully started disposable PostgreSQL and executed the SQL. The first eight assertions passed. The ninth assertion failed because its fixture omitted the inactive commercial relationship row, so the test accidentally treated that organization as a standalone restaurant. The fixture was corrected in commit `b99f0ffab160c01f84a428bcb4a314c97dbdec8c`. The workflow file was also updated to run psql with `-X`. A rerun against the corrected commit has not yet been confirmed; therefore the corrected test is **not yet green**.

## Safety

- No production database access or mutation.
- No production DDL/DML.
- No changes to `main`.
- No customer, menu, order or tenant rows read.
- No full migration replay or guessed historical bootstrap.
