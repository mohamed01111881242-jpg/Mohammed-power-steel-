# Reconciliation branch checkpoint — 2026-12-24

- Branch: `reconcile/main-dev-safety-2026-12-24`
- Base: `main` at `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`
- First commit: `ea5495e0a41de2046caf26a60394678e83411899`
- Current purpose: isolated review only; not a release branch and not a merge candidate yet.

## Verified main-side assets retained
The new branch starts from main, so it retains the main versions of:
- `commercial-admin.html` — blob `45310b686a6a7021290e82fef50f70abb6f3a417`
- `commercial-owner.js` — blob `134f9db230fa729e21747535ac3680dff50105ee`
- `supabase/audits/production-courier-rls-and-anon-rpc-review-20261221.md` — blob `d46a54182677c6edcfe3bfe8e7b7be9b46fc8954`
- `.github/workflows/deploy-pages.yml` — blob `8816ddba57d5963bf30c8a7774a473819084806b`

## Critical follow-up from direct blob comparison
All four files above have different blob SHAs on `feature/maaref-commercial-platform`. Therefore, none should be copied wholesale without a line-level review:
- `commercial-admin.html`: main 12,955 chars; development 19,224 chars.
- `commercial-owner.js`: main 18,630 chars; development 27,499 chars.
- courier RLS audit: main 23,609 chars; development 29,502 chars.
- `deploy-pages.yml`: main 4,355 chars; development 3,096 chars.

The isolated branch currently differs from main by exactly one file: this reconciliation audit. No application code or workflow has been merged into it.

## Next safe operation
Perform a line-level three-way review of these four files against merge base `f15bff0dd8117dfe735113a164b7f75276c7494f`. Preserve both sides' independent changes, especially:
- production release preview checkout and the production-root publishing contract;
- development's isolated commercial preview and owner-read modules;
- the current main and development owner-console functionality;
- all courier RLS findings and later hardening notes.

Only after that review should a new candidate commit be assembled and tested. Do not merge this branch to main, change CNAME/domain state, run production migrations, or enable atomic checkout.


## Verified continuation checkpoint (2026-12-24)
- Latest known reconciliation branch comparison: the reconciliation branch is ahead of `main` and 0 commits behind; use the live GitHub compare for the exact count.
- Current `main` SHA: `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`.
- Owner-console static CI run #3 (`51569503348`) completed successfully. Its job steps confirm checkout, Node setup, and the static HTML/JavaScript wiring test all passed.
- The disposable PostgreSQL replay/concurrency test run (`51559313269`) completed successfully. It tested the proposal in a disposable fixture only, including idempotency and concurrent same-key submissions; this is not production schema validation.
- The atomic checkout fail-closed safety run (`51506804868`) completed successfully. This confirms the release guard, not that checkout is ready to enable.
- Production food-order checkout remains disabled. The proposal remains unapproved for production until exact-schema validation, security review, and explicit release approval.
- Cloudflare Workers build failure remains unresolved. GitHub's available check summary did not expose the Cloudflare build log. No paid browser automation was used; no Cloudflare retry/configuration change was made.
- No PR, merge to `main`, Pages deployment, CNAME activation, production SQL, or production write was performed.
- Next safe free work: continue repository-level source/test review and maintain isolated CI evidence. Cloudflare's private build log still requires accessible Cloudflare account logs; do not claim its cause is known.


## Restaurant checkout containment carried into reconciliation (2026-12-24)
- Review found that `main` and the reconciliation branch still contained the legacy three-write restaurant checkout path: parent `service_requests` insert, `restaurant_order_items` insert, then `save_food_order_handoff` RPC.
- The development branch already had a fail-closed flag, but that protection had not been carried into this main-based reconciliation branch. A passing test on development did not prove this branch was protected.
- Added the same fail-closed behavior to this branch's `restaurant-checkout.html`: `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`; the signed-in UI disables the confirmation button and explains the pause; the submit handler exits before the first database write. The old multi-write code remains unreachable while the flag is false.
- Extended `supabase/tests/owner-console-reconciliation-static.test.mjs` to assert the flag, early submit guard, guard-before-first-write ordering, and no-write user message.
- Extended `.github/workflows/owner-console-reconciliation-check.yml` path filters to run when `restaurant-checkout.html` changes.
- The latest push-triggered workflow run has not yet been returned by GitHub Actions lookup. Therefore the new combined checkout/owner-console test is **pending CI verification**, not passed.
- This is a safety containment only; it does not restore ordering. Do not enable the flag until the authoritative schema dependencies, atomic RPC, full disposable replay, and release approval gates are satisfied.
- No production database changes, `main` changes, PR, merge, Pages deployment, or CNAME activation were made.
