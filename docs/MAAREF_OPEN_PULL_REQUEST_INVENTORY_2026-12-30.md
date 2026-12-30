# Maaref repository open pull request inventory
Date: 2026-12-30

## Purpose
Read-only triage inventory. It does not merge, close, rebase, or deploy production.

## Snapshot
The repository API returned 68 open pull requests in the latest inventory. Many are stacked on feature branches rather than based on main. A green mergeability flag alone is not evidence that they can be merged independently.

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

Acceptance: keep bus closure read-only until passenger reconciliation is proven. A trip with confirmed or boarded passengers must be blocked. No automatic no-show. Do not mutate production trips from this diagnostic.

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
- #40 Maawedak workspace proposal (keep separate; no integration before explicit authorization)

## Immediate blockers and safe decisions
1. The open PR set is too large to merge as a batch. Several PRs depend on other feature branches; merging them directly into main can bypass prerequisites.
2. #104 JavaScript validation and full disposable PostgreSQL replay passed (runs 52738378195 and 52738378224). The diagnostic remains read-only; a passing dry-run is not a production trip mutation.
3. #105 JavaScript, Cloudflare static build, and full disposable PostgreSQL replay all passed. The replay initially hit Docker registry rate limiting and port 54322 conflict, then the retry completed successfully (run 52734114344).
4. #106 JavaScript and full disposable migration replay passed (runs 52734433043 and 52734432959).
5. #107 and #108 both have successful JavaScript and full disposable migration replay runs (respectively 52734734165/52734734276 and 52735329748/52735329794).
6. #109 JavaScript passed, but its full replay was cancelled (run 52736208978). #110 JavaScript passed, but its full replay was cancelled (run 52736806964). Neither cancellation is a runtime pass; handoff state-transition and Qafla recovery tests remain open.
7. #111 JavaScript and full disposable migration replay passed after its inventory update (runs 52740279824 and 52740279846).
8. #99 protected-route cache regression test passed (run 52740592528); this does not prove Android real-device behavior or complete login/logout lifecycle.
9. #89: direct file inspection found eight concatenated copies of the draft migration and a malformed activity_code guard. The migration was reconstructed as one canonical 221-line SQL transaction with a complete regex/type/exception guard. #95 was then synchronized with #89 using a two-parent merge commit (31cbd8cf4f6a89bef306c67158a2ba13175fe7bd); compare now reports 11 commits ahead and 0 behind. The canonical #89 migration is retained in #95 under its expected 20261230150000 filename. The new isolated workflow run 52743189166 failed at the fail-closed preflight before PostgreSQL startup; inline JavaScript passed. Exact blockers: duplicate versions 20261206023000 and 20261206030000, unversioned 20261127_directory_and_profiles.sql, SETUP.md historical source history not fully verified, and 12 courier/platform-delivery relations with no authoritative CREATE TABLE source. No SQL replay ran. Cloudflare previously reported both previews as Failed / Not deployed. Both PRs remain unverified; do not treat their SQL changes as passed.
10. Supabase production access was unavailable to this session; no production database query or trip mutation was performed. The exact test trip ID was not established from repository data. A zero-row dry-run in disposable CI is not evidence that production has no open trips.


11. أُضيف ملف `supabase/audits/platform-courier-schema-export-readonly.sql` في commit `948c80b5307de5056fd0bb1d164f7beaea8efc62`. هو استعلام كتالوج للقراءة فقط يجمع الأعمدة والقيود والفهارس وسياسات RLS والمحفزات وبيانات تعريف الدوال للجداول المستهدفة؛ لم يُشغّل على Supabase ولم يُصدّر أي بيانات إنتاج. الغرض توفير طريقة موحدة لاستعادة الأدلة الناقصة دون إنشاء DDL تخميني.


12. أُضيفت وثيقة `docs/MAAREF_MIGRATION_HISTORY_RECOVERY_PLAN_2026-12-30.md` في commit `3e19dab3c011d68e5c9d22468295d256de109193`. توضح أن ملفات كل زوج من الإصدارين 20261206023000 و20261206030000 مختلفة وظيفيًا وليست نسخًا مكررة، وأن إعادة التسمية الموجودة في workflow الكامل مؤقتة داخل CI فقط. كما تسجل الفرق بين إعادة تسمية CI لملف bootstrap ذي 8 أرقام وبين تغيير سجل الإنتاج، وتحدد الأدلة المطلوبة قبل استعادة 12 جدولًا ناقص المصدر.

## Recommended completion sequence
1. Resolve the five fail-closed preflight blockers (two duplicate migration versions, one unversioned migration, incomplete SETUP.md historical source record, and 12 missing courier/platform-delivery CREATE TABLE sources), then rerun isolated PostgreSQL replay for #89/#95; diagnose Cloudflare preview build failures separately.
2. Complete #110 delivery proof runtime tests and #109 Qafla recovery tests on disposable databases/mocked providers.
3. Resolve #105/#106 staff permission consistency, then #102/#107/#108 audit evidence.
4. Reconcile the three-portal foundation (#90–#100) and merge only dependency-complete, tested slices.
5. Work through delivery/restaurant chain (#64–#72, #56, #61–#62, #100, #109–#110).
6. Work through bookings/bus/sports and remaining admin/AI/support workstreams.
7. Promote production only after full checks, human review, and explicit release approval.

## Latest verification snapshot (2026-12-30)
- #89: migration rebuilt from eight concatenated copies into one canonical 221-line transaction; activity_code guard repaired; #95 now contains the same canonical migration. Latest #95 workflow run 52743189166 reached preflight, where the repository history was blocked before SQL replay; Cloudflare preview build FAILED / not deployed.
- #95: synchronized onto latest #89 head by merge commit 31cbd8cf4f6a89bef306c67158a2ba13175fe7bd; compare is 11 ahead / 0 behind; review migration remains 115 lines with one transaction; isolated workflow run 52743189166 FAILED at preflight before SQL replay; inline JS PASS; Cloudflare preview build previously FAILED / not deployed.
- #99: protected-route cache regression test PASS.
- #104: JS PASS; disposable PostgreSQL replay PASS.
- #105: JS PASS; Cloudflare static build PASS; disposable PostgreSQL replay PASS after retry.
- #106: JS PASS; disposable PostgreSQL replay PASS.
- #107: JS PASS; disposable PostgreSQL replay PASS.
- #108: JS PASS; disposable PostgreSQL replay PASS.
- #109: JS PASS; disposable PostgreSQL replay CANCELLED.
- #110: JS PASS; disposable PostgreSQL replay CANCELLED.
- #111: JS PASS; disposable PostgreSQL replay PASS.

A green mergeability flag does not override branch dependencies or cancelled/failed/missing checks. Keep these PRs open and draft until each acceptance gate is met.

## Explicit non-actions
- No PR was merged or closed by this inventory.
- No production deployment, schema mutation, payment, WhatsApp message, or notification was triggered.
- No bus trip was closed because the exact trip could not be identified through the currently connected database account.
