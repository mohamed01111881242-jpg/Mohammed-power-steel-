# Marsool pre-DDL executable test blueprint — 2026-12-29

Status: design/test blueprint only. No Marsool tables, functions, policies, or migrations are created by this file.
Branch: `feat/automatic-egypt-city-boundaries-2026-12-28`

This blueprint turns the approved Marsool architecture and authorization matrix into a fixture plan and acceptance gates. It deliberately avoids inventing SQL against tables that do not exist yet.

## 1. Disposable fixture identities

Create all identities inside a rollback-only transaction or a freshly created disposable Supabase stack:

- Platform owner: one user present in the canonical `platform_admins` fixture.
- Platform staff: one active `platform_admin_staff` user with exactly one Marsool read permission; one staff user without it.
- Company A and Company B: two existing `delivery_company` organizations with distinct owner/admin representatives.
- Contract A: approved and active for Company A.
- Contract B: draft or submitted for Company B; it must not authorize operations.
- Company A courier: active Marsool company-courier membership attached to Contract A.
- Company B courier: active membership only if/when Contract B becomes active; before that, it must be ineligible.
- Freelance courier: active Marsool freelance profile, with no company contract membership.
- Supervisor A and Supervisor B: each assigned to a different Marsool group; preserve the configured shift-start and supervisor binding.
- Customer A and Customer B: separate authenticated customer identities.

Never use `platform_courier_profiles`, `platform_delivery_assignments`, `platform_courier_wallet_ledger`, restaurant-direct courier profiles, or legacy courier groups as Marsool fixtures.

## 2. Authorization positive tests

| ID | Actor | Operation | Expected |
|---|---|---|---|
| POS-01 | Platform owner | List contracts and groups | Allowed through owner-only server function |
| POS-02 | Staff with explicit read permission | Read permitted Marsool administration view | Allowed; no mutation capability implied |
| POS-03 | Company A representative | Read Contract A and submit a contract request | Own-company scope only; submission does not activate |
| POS-04 | Supervisor A | Read roster and operational queue for Group A | Group A only |
| POS-05 | Active freelance courier | Read own eligible offers and assignments | Own records only |
| POS-06 | Company A courier | Read own task after checking active Contract A and membership | Allowed only while both remain active |
| POS-07 | Customer A | Create and read own delivery request | Own customer scope only |
| POS-08 | Eligible actor | Execute one valid state transition | Exactly one state event; financial posting only when transition requires it |

## 3. Authorization negative tests

| ID | Attempt | Expected |
|---|---|---|
| NEG-01 | Anonymous client enumerates Marsool contracts, profiles, requests, assignments, events, or ledgers | No rows / permission denied |
| NEG-02 | Company A representative reads or changes Company B contract, roster, or courier membership by guessed UUID | Denied with no existence leak |
| NEG-03 | Company A representative attempts contract approval or activation | Denied; only platform owner path can approve |
| NEG-04 | Generic organization owner/admin uses ordinary `memberships` to access Marsool operations without an active Marsool contract | Denied |
| NEG-05 | Company courier acts after contract suspension, expiry, or termination | No new offers/dispatches; existing accepted work and liabilities remain readable to authorized parties |
| NEG-06 | Company courier with revoked/inactive Marsool membership attempts presence, offer response, or status update | Denied immediately |
| NEG-07 | Freelance courier attempts company-only action or claims a company contract ID | Denied; kind and contract derived server-side |
| NEG-08 | Company courier attempts freelance-only action or reads freelance profile data | Denied |
| NEG-09 | Supervisor A reads or mutates Group B by guessed UUID | Denied |
| NEG-10 | Supervisor changes group supervisor, contract terms, global pricing, or shift-start outside delegated permission | Denied |
| NEG-11 | Customer A reads Customer B request or obtains protected pickup/dropoff details before the allowed lifecycle stage | Denied / redacted |
| NEG-12 | Client directly inserts, updates, or deletes dispatch events, audit events, finance ledger rows, or settlement rows | Denied |
| NEG-13 | Staff without the named Marsool permission calls staff or owner administration RPC | Denied |
| NEG-14 | Staff with read-only permission attempts contract approval, pricing mutation, group reassignment, or financial posting | Denied |

## 4. State, idempotency, and concurrency tests

| ID | Race / retry | Required invariant |
|---|---|---|
| CON-01 | Two couriers accept the same open offer simultaneously | Exactly one winner; one active assignment |
| CON-02 | Same courier submits accept twice (same idempotency key) | Same stable result; no duplicate assignment/event |
| CON-03 | Two dispatch workers offer the same request simultaneously | At most one valid active offer per policy |
| CON-04 | Contract suspension races with offer acceptance | A single serialized decision: no acceptance based on a contract already suspended at the transaction's authorization point |
| CON-05 | Company membership revocation races with offer acceptance | Revoked membership cannot win after revocation is effective |
| CON-06 | Supervisor reassignment races with supervisor action | Action is scoped to the effective assignment at commit time |
| CON-07 | Delivery completion is retried after network timeout | One delivered transition and one finance posting set |
| CON-08 | Two completion requests arrive concurrently | One transaction wins; no partial wallet/ledger state |
| CON-09 | Cancellation races with pickup | One legal terminal/forward transition; no contradictory event history |
| CON-10 | Pricing policy changes after quote but before acceptance | Accepted request retains its immutable quoted policy/version; no silent repricing |
| CON-11 | Reassignment follows expired/rejected offer | Prior offer is closed and evented before new offer is issued |
| CON-12 | `Hatli Maak` add-on is retried or its purchase amount changes | No duplicate purchase/fee; new total requires explicit customer approval |

## 5. Finance invariants

- Every Marsool financial row references a Marsool request/assignment and stores the courier kind and applicable company-contract version.
- Freelance 15% administration share applies only to the eligible service fare, never to goods value, custody principal, or purchase reimbursement.
- Company-courier settlement follows the active contract snapshot; do not add the freelance 15% share on top of a company split.
- Goods purchases, courier earnings, platform revenue, custody, and supplier remittance remain separate accounting dimensions.
- Direct client writes to all finance and settlement ledgers are denied.
- Delivery completion and all required postings occur atomically; rollback leaves neither a delivered status without its postings nor postings without a delivered status.
- A duplicate request or retry cannot duplicate any posting. Unique business keys/idempotency constraints must be selected and tested before DDL approval.

## 6. Operational and privacy invariants

- Group shift start is the administrator-configured value for that specific group; do not infer it from a courier's latest GPS location.
- The assigned supervisor is explicit and group-scoped.
- Courier location and customer address exposure follow request state and task ownership; no broad company-wide address visibility by default.
- Contract suspension blocks new work but does not erase active assignments, historical events, receivables, custody, or settlement obligations.
- No Marsool authorization may be inferred from legacy direct-restaurant courier records or generic `platform/company` group membership.

## 7. Required test execution order

1. Prove the full canonical migration replay and the current membership/owner-registry baseline on the latest branch head.
2. Build disposable Marsool fixtures only after the schema design is approved.
3. Implement the first Marsool schema migration in an isolated branch/database, never production.
4. Run POS and NEG authorization tests before UI integration.
5. Run all concurrency cases with independent database sessions and deterministic barriers; simple sequential SQL is not evidence of race safety.
6. Verify finance atomicity, idempotency, and rollback using injected failures at each posting stage.
7. Run API/browser isolation tests for customer, freelance courier, company courier, supervisor, company representative, staff, and platform owner.
8. Keep Android installation, authentication, background location, push/sound notifications, and real-device acceptance as separate release gates.

## 8. Release blockers

- Latest-head CI replay and all baseline authorization tests must pass.
- No unresolved production-vs-branch migration drift affecting the authorization base.
- Every privileged RPC has explicit owner/staff/company/supervisor/courier/customer checks, fixed search_path, narrow grants, and negative tests.
- No direct client mutation of dispatch, audit, or finance ledgers.
- Real concurrent tests demonstrate single-winner assignment and atomic, idempotent settlement.
- No production write, main merge, or deployment without explicit approval.


## 10. High-value request partner courier (mandatory workflow)

This is a second, assisting courier on the same request, not a reassignment and not a second delivery request.

- The primary courier remains the accountable owner of the original request and its delivery lifecycle.
- For an eligible high-value request, the primary courier may request a partner courier through Support and must provide a reason.
- Support selects an eligible partner and sends a separate assistance offer. The partner may accept or decline.
- Before acceptance, the partner sees only the minimum offer information; pickup and drop-off addresses and protected customer details are withheld.
- After explicit acceptance, the partner receives only the address/task details needed for the approved assistance.
- The partner can end their assistance. That action closes only the partner participation; it must never mark the original request delivered, cancelled, or otherwise closed.
- The primary courier remains responsible for the original request even while the partner is assisting.
- Partner compensation must be explicitly agreed and displayed before the partner accepts. The primary courier's earnings must not be automatically reduced to fund it.
- Maintain separate payable/earning entries for primary and partner, both linked to the same original request and assistance record. No duplicate delivery fare, no double completion posting, and no mixing partner compensation with goods/custody amounts.
- Support selection, reason, offer, acceptance/decline, address reveal, assistance start/end, compensation agreement, and any settlement approval must be auditable and permission-scoped.
- The workflow must be available only through the support-controlled process; no client may attach an arbitrary partner or set compensation directly.

### Partner-courier acceptance tests

| ID | Scenario | Required invariant |
|---|---|---|
| PART-01 | Primary requests partner for an eligible high-value request with reason | Request is recorded against the original request; no second delivery request is created |
| PART-02 | Ineligible/low-value request attempts partner flow | Rejected unless an authorized policy explicitly permits it |
| PART-03 | Support selects an eligible partner | Only authorized Support can select; selection and reason are audited |
| PART-04 | Partner views offer before accepting | No pickup/drop-off address or protected customer details disclosed |
| PART-05 | Partner accepts | Address disclosure occurs only after acceptance and is scoped to the assistance |
| PART-06 | Partner declines or offer expires | Primary request remains active and assigned to primary courier |
| PART-07 | Partner ends assistance | Only partner participation closes; original request remains under primary courier |
| PART-08 | Partner attempts to mark original request delivered/cancelled | Denied unless separately authorized as primary under an explicit handover policy; no implicit handover exists |
| PART-09 | Compensation is changed after offer | Requires a new explicit agreement before acceptance; no silent change after acceptance |
| PART-10 | Partner payout and primary payout are posted | Separate payable entries; no automatic deduction from primary; idempotent and request-linked |
| PART-11 | Support user without partner-management permission selects partner | Denied and audited |
| PART-12 | Two partner offers are accepted concurrently for one assistance slot | At most the configured number of active partners; default one until policy says otherwise |
| PART-13 | Primary request is cancelled/completed while partner is active | Defined server-side closure/settlement of assistance; no orphan active partner and no duplicate completion |
| PART-14 | Partner attempts to read another request's assistance or addresses by guessed UUID | Denied without cross-request data leakage |

### Partner concurrency and finance gates

- Serialize partner acceptance against offer expiry, primary request terminal transitions, and support cancellation.
- Store the agreed compensation snapshot and the accepting partner identity; later policy changes do not rewrite it.
- Partner assistance is not a second delivery assignment and must not create a second customer delivery charge by default.
- Any partner fee charged to the customer, if ever introduced, requires a separate explicit product/pricing decision and customer disclosure; it is not inferred here.
- If partner payout posting fails, the transaction must not leave a partial payable or alter the primary courier's payable.
- Retries must not duplicate either courier's earning entry or the assistance event history.

## 11. Current execution status

The workflow run previously associated with the owner-registry expansion (run 577, head `7e718bd0972901fc38679fdc018cbea5755ecd87`) was observed as `cancelled` with no jobs returned. It is not a pass. This file is a specification only and does not substitute for CI evidence.
