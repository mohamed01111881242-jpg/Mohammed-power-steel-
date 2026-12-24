# Development vs main reconciliation audit — 2026-12-24

## Scope and safety
Read-only GitHub comparison and read-only Supabase catalog inspection only.
No merge, rebase, force-push, production DDL/DML, or product/permission state changes were performed.

## Branch comparison
- Base: `main` at `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`
- Development: `feature/maaref-commercial-platform` at the last known development head `0b34c129075f59732fc45d17f201153f4a7a26dc` (refresh the head before any later operation).
- Merge base: `f15bff0dd8117dfe735113a164b7f75276c7494f`
- GitHub compare: `diverged`, development ahead 1422 commits and behind 16; 300 changed file entries in the comparison response.
- Important: ahead/behind counts describe commit graph distance, not a count of independently releasable features. Do not infer that all 1422 commits are safe to merge as one batch.

## Six files changed on main after the merge base
The merge-base-to-main comparison reports 16 main-side commits touching six files:

1. `.github/workflows/deploy-commercial-support-preview.yml` — main has the older manual-only workflow; development adds push-on-development and additional digital-menu preview links plus owner-read modules. Preserve the development preview behavior, but review its checkout and artifact scope separately.
2. `.github/workflows/deploy-pages.yml` — main checks out `release/maaref-launch-2026-12-19` and publishes it under `preview-commercial/`; development omits that checkout and rsync. This is a material production deployment behavior difference. Do not overwrite either version blindly.
3. `CNAME` — absent on main, present on development as `maaref-market.owns.it.com`. Main's Pages workflow explicitly removes `_site/CNAME` with a comment that the custom domain is unapproved. A merge may conflict or reintroduce the domain file; keep domain activation separate from branch reconciliation.
4. `commercial-admin.html` — added on main. Preserve and compare with the commercial owner console on development before integration.
5. `commercial-owner.js` — added on main. Preserve and inspect dependencies before integration.
6. `supabase/audits/production-courier-rls-and-anon-rpc-review-20261221.md` — added on main. Preserve this security audit; do not drop it during conflict resolution.

## Recommended reconciliation sequence
1. Freeze current branch heads and create a disposable reconciliation branch from the current main SHA.
2. Bring forward only the reviewed main-only files/changes into that branch, beginning with the security audit and owner-admin files.
3. Resolve the Pages workflow deliberately: production root remains sourced from main; the release preview checkout remains explicit; commercial feature preview remains isolated under its own path. Keep `CNAME` out of the deployment artifact until DNS/TLS/domain approval.
4. Run the relevant static, preview, and deployment workflows on the disposable branch.
5. Review the complete resulting diff and deployment artifact before proposing any PR. No automatic merge or production write is authorized by this audit.

## Live menu schema compatibility evidence
Read-only production samples show:
- `restaurant_menu_items.price_options` is a JSON array of objects such as `{"name":"عادي","price":55}` and `{"name":"دبل","price":85}`.
- `restaurant_menu_items.addons` is a JSON array of objects such as `{"name":"طحينة","price":5}`.
- `restaurant_order_items` snapshots use `variant_name`, `quantity`, `unit_price_egp`, `addons`, `extras_total_egp`, and `line_total_egp`; the live check constraint enforces the line-total formula.
- Handoff columns and checks match the proposal's intended eight-argument handoff call shape.
- These observations establish shape-level compatibility only. They do not certify the proposal against every trigger, policy, grant, FK, and full schema dependency.

## Release decision
- Keep `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`.
- Keep `create_food_order_atomic_v2` proposal-only; do not promote it to migrations yet.
- Keep production and main unchanged.
- Remaining gates: full dependency/schema parity, original migration-source recovery or complete authorized schema bundle, isolated replay against a faithful baseline, and explicit approval for product lifecycle and `tenant.manage_restaurants` capability state.
