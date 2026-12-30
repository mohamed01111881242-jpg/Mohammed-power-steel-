# Maaref repository open pull request inventory
Date: 2026-12-30

## Purpose
This is a read-only triage inventory of open pull requests. It does not merge, close, rebase, or deploy anything.

## Snapshot
The repository API returned 68 open pull requests in the latest inventory. Many are stacked on feature branches rather than based on main, so a green mergeability flag alone is not evidence that they can be merged independently.

## Workstreams and dependency order

### A. Three-portal foundation and request lifecycle
- #90 three-portal foundation (main-based)
- #91 request lifecycle audit (depends on #90)
- #92 delivery state consistency (depends on #91)
- #93 isolated database delivery test runbook (depends on #92)
- #94 markup fixes (depends on #92)
- #96 courier preview (depends on #94)
- #98 platform completion plan (depends on #94)
- #99 protected portal cache fix (depends on #94)
- #100 delivery handoff release gate (depends on #94)
- #97 admin control center preview (based on admin recovery branch)

Acceptance: one coherent base branch, auth-gated customer/provider/courier/admin portals, end-to-end request lifecycle tests, no production merge until checks pass.

### B. Company onboarding and tenant isolation
- #89 secure company onboarding drafts (based on company-management completion)
- #95 admin-only company onboarding review (depends on #89)
- #102 tenant and staff permission audit
- #105 safe staff permission UI
- #106 staff permission contract tests
- #107 Qafla/delivery tenant review
- #108 CI runtime evidence

Acceptance: customers may request a company/app; only Maaref administration may review, provision, approve, and activate it. Tenant boundaries and role permissions must be tested with separate authenticated sessions.

### C. Delivery, courier, and restaurant orders
- #45 concurrency test (older non-main base)
- #48 delivery promotion dependency audit
- #56 atomic checkout full-schema test
- #61 checkout idempotency
- #62 atomic customer checkout
- #64 restaurant operations source recovery
- #65 road-distance pricing core
- #66 trusted route provider configuration
- #67 per-organization pricing
- #68 pickup locations and route snapshots
- #69 trusted one-time delivery quote binding
- #70 checkout quote UI
- #71 high-value delivery support
- #72 courier ledger audit
- #87 internal courier app
- #100 delivery handoff gate
- #109 handoff and Qafla recovery gates
- #110 handoff proof contract

Acceptance: no real checkout or delivery activation until trusted route service, atomic order state, tenant-bound assignment, proof, idempotency, and finance ledger behavior pass runtime tests. Public OSRM is not production SLA.

### D. Bus, bookings, sports, and salons
- #46 bus consolidation
- #50 bookings and sports foundation
- #75 isolated sports bookings
- #77 temporary courier shared module
- #78 unified bookings hub
- #79 support department RBAC audit
- #80 salon and bus bookings foundation
- #81 temporary courier isolation
- #84 test-only combined migration chain
- #104 read-only bus 90-minute closure diagnostic

Acceptance: keep bus closure read-only until passenger reconciliation is proven. A trip with confirmed or boarded passengers must be blocked. No automatic no-show. Do not run a browser timer or mutate production trips from this diagnostic.

### E. Administration, AI, support, and growth
- #5 customer AI negotiation
- #7 integration release branch
- #8 AI Workforce
- #10 duplicate provider offers
- #11 project workspace and opportunity radar
- #12 collective deals
- #13 Cloudflare Worker preview configuration
- #14 ambassadors
- #15 nested admin workspaces
- #47 courier support desk
- #53 supervisor access/audit
- #57 owner dashboard visibility
- #58 SLA sound preference
- #59 owner login gate
- #60 customer support navigation
- #63 owner login browser tests
- #76 assistant browser acceptance
- #88 admin authentication gate

Acceptance: login must gate dashboard visibility; admin actions must be permission-checked server-side; AI/WhatsApp sending needs tenant authorization, approval, consent, and duplicate-send reconciliation.

### F. Cross-cutting release hygiene
- #49 safe Pages/provider release polish
- #41 Pages artifact source exclusion
- #39 verified-domain storefront branding
- #40 Maawedak workspace proposal (must remain separate; no integration before explicit authorization)

## Immediate blockers and safe decisions
1. The open PR set is too large to merge as a batch. Several PRs depend on other feature branches; merging them directly into main can bypass prerequisites.
2. #104's latest bus dry-run workflow failed because the passenger-decision assertion had a SQL syntax error. That assertion was corrected in a follow-up commit, but the corrected commit has not yet produced a verified passing workflow run.
3. #110's latest migration replay was cancelled; its static JavaScript validation passed. Do not treat its contract test as behavioral end-to-end proof.
4. #109 documents Qafla send recovery and handoff state-transition risks; no unsafe retry/reset or production behavior change should be made without fault-injection and trigger tests.
5. Supabase project access was unavailable to this session (linked-account selection error). No production database query or trip mutation was performed. The exact test trip ID was not established from repository data.
6. The bus dry-run SQL returns zero rows in the disposable CI database snapshot; this is not evidence that production has no open trips.

## Recommended completion sequence
1. Reconnect Supabase project access and identify the exact test trip using route/date/status and trip ID; close only that explicitly authorized test trip after confirming it is not a real passenger service.
2. Complete and pass #104 read-only SQL diagnostics.
3. Complete #110 delivery proof tests and #109 Qafla recovery tests on disposable databases/mocked providers.
4. Resolve #105/#106 staff permission consistency, then #102/#107/#108 audit evidence.
5. Reconcile the three-portal foundation (#90–#100) and merge only dependency-complete, tested slices.
6. Work through delivery/restaurant chain (#64–#72, #56, #61–#62, #100, #109–#110).
7. Work through bookings/bus/sports and remaining admin/AI/support workstreams.
8. Promote production only after full checks, human review, and explicit release approval.

## Explicit non-actions
- No PR was merged or closed by this inventory.
- No production deployment, schema mutation, payment, WhatsApp message, or notification was triggered.
- No bus trip was closed because the exact trip could not be identified through the currently connected database account.
