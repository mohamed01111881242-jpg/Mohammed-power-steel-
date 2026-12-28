# Marsool partner-courier lifecycle contract — 2026-12-29

Status: implementation contract for the feature branch; schema-neutral. This document defines behavior and invariants, not SQL DDL. No production objects or writes.

## 1. Domain rule

A partner courier is a second participant assisting the primary courier on the same Marsool delivery request. It is not a replacement assignment, a second delivery request, or a second customer delivery charge.

- One original request remains the source of truth.
- The primary courier remains accountable for the delivery lifecycle.
- The partner has a bounded assistance role and cannot complete, cancel, reassign, or transfer ownership of the original request.
- Default active partner capacity is one per request. Any increase requires an explicit platform policy.

## 2. Lifecycle state machine

Assistance states:

`requested` → `support_review` → `offered` → `accepted` → `active` → `completed`

Alternative terminal states: `declined`, `expired`, `cancelled`, `rejected`.

Rules:
- Primary courier may create a request only for an eligible high-value request and must supply a non-empty reason.
- Eligibility is evaluated server-side using the request's approved value/risk policy; clients cannot self-assert eligibility.
- Support review is mandatory. Only a support actor with the dedicated partner-management permission may select a candidate and issue an offer.
- The offer contains the assistance scope, agreed compensation, expiry, and a minimal safe task summary.
- The partner must explicitly accept the exact offer version. Any change to scope or compensation invalidates the prior offer and requires a new acceptance.
- Acceptance atomically reserves the single partner slot and checks that the original request remains open and the primary assignment remains valid.
- `active` begins only when the partner starts the assistance through the trusted server action.
- Partner completion closes only the assistance participation. The original request remains with the primary courier.
- If the original request becomes terminal while assistance is active, the server closes/settles the assistance under one defined terminal rule and records why; no orphan active participation is allowed.

## 3. Minimum data contract

The eventual schema must represent, at minimum:

### Assistance record
- Stable assistance ID and original Marsool request ID.
- Primary assignment ID and primary courier user ID.
- Requesting actor, reason, request timestamp.
- State, state version, created/updated timestamps.
- Support reviewer/selector identity and decision timestamps.
- Selected partner courier identity and eligibility snapshot.
- Offer expiry and offer version.
- Accepted/declined/started/ended timestamps and end reason.
- Idempotency key for creation and each mutating transition.

### Compensation snapshot
- Currency (EGP), amount, calculation/approval source, and immutable offer version.
- Who proposed and who approved the amount.
- Partner's explicit acceptance timestamp and accepted offer version.
- Separate payable reference for the partner; separate primary payable remains untouched.
- No inferred percentage, no automatic deduction from primary earnings, and no goods/custody value in the assistance amount.

### Audit events
Append-only events for request, support review, candidate selection, offer issuance, offer view, accept/decline, address reveal, start, progress, end, cancellation, compensation approval, and settlement.
Each event records actor, role/scope, assistance ID, original request ID, timestamp, idempotency key, and safe before/after metadata. Sensitive address values must not be copied into generic audit JSON.

## 4. Address and privacy policy

Before partner acceptance:
- Partner may see request reference, broad service area, task class, estimated assistance window, and compensation offer.
- Partner must not see exact pickup/drop-off address, customer phone, access codes, or other protected customer details.

After acceptance:
- Reveal only the minimum address/contact details required for the approved assistance scope.
- Access is bound to the partner identity, assistance ID, and active lifecycle.
- Decline, expiry, cancellation, completion, or revocation removes further access; historical audit remains.
- Guessed UUIDs, direct table reads, or another partner's assignment must not bypass these checks.

## 5. Responsibility and action matrix

| Action | Primary courier | Partner courier | Authorized Support | Platform owner |
|---|---|---|---|---|
| Request assistance with reason | Yes | No | May create only under an audited support workflow | Yes |
| Select candidate / issue offer | No | No | Yes, dedicated permission | Yes |
| Accept / decline offer | No | Yes, own offer only | No | No |
| Start / end partner participation | No | Yes, own accepted participation | May cancel with recorded reason | Yes |
| Change original delivery status | Yes, under normal request policy | No | Only existing separately authorized support process | Policy-defined |
| Change agreed compensation after acceptance | No | No | No silent edits; new amendment and partner consent | Audited exceptional process |
| Complete original delivery | Primary only under normal proof rules | No | No implicit completion | Policy-defined |

No support action silently transfers primary responsibility to the partner. A future handover feature would require a separate explicit product decision, state machine, proof flow, and tests.

## 6. Finance invariants

- Partner assistance is a separate service payable, not a second delivery fare.
- Primary courier's payable is calculated by the original request policy and is not reduced automatically.
- Partner payable is fixed by the accepted compensation snapshot.
- No partner compensation is calculated as a percentage unless a future policy explicitly defines it.
- No share is applied to goods value, custody principal, customer remittance, or purchase reimbursement.
- Posting is idempotent on the assistance/settlement business key.
- Partner payout failure cannot partially mutate the primary courier payable.
- Assistance closure and its payable decision must be transactionally consistent; retry cannot create duplicate payable or duplicate event.
- If the original request is cancelled before assistance starts, no partner payable is created unless a separately approved cancellation-compensation policy applies.
- If assistance has started, any earned amount is determined by an explicit approved policy snapshot; do not invent a pro-rata formula.

## 7. Required server actions (names are conceptual)

- `marsool_request_partner_assistance(request_id, reason, idempotency_key)`
- `marsool_support_review_partner_request(assistance_id, decision, reason)`
- `marsool_support_offer_partner(assistance_id, partner_user_id, compensation_snapshot, expires_at, idempotency_key)`
- `marsool_partner_respond_to_offer(assistance_id, offer_version, accept, idempotency_key)`
- `marsool_partner_start_assistance(assistance_id, idempotency_key)`
- `marsool_partner_end_assistance(assistance_id, end_reason, idempotency_key)`
- `marsool_support_cancel_partner_assistance(assistance_id, reason, idempotency_key)`
- `marsool_get_partner_offer_details(assistance_id)`

Every action must derive actor identity from the authenticated session, verify current role and scope, use fixed search_path, and apply narrow execute grants. Client-supplied courier IDs, role labels, request values, compensation totals, or address-reveal flags are never trusted.

## 8. Concurrency and idempotency acceptance tests

| ID | Concurrent operation | Required result |
|---|---|---|
| PC-01 | Two support agents offer two partners for the same one-slot request | At most one active accepted partner |
| PC-02 | Partner accepts while primary cancels request | Serialized outcome; no accepted orphan assistance |
| PC-03 | Partner accepts while primary assignment is revoked/reassigned | Acceptance denied unless primary assignment is still valid at commit |
| PC-04 | Offer expires while partner accepts | Exactly one winner according to transaction serialization; expired offer cannot later activate |
| PC-05 | Support changes compensation while partner accepts old version | Old version either accepted unchanged or rejected; never silently rewritten |
| PC-06 | Partner ends assistance while original request is completed | One consistent terminal state; no duplicate settlement |
| PC-07 | Two retries of partner acceptance/start/end | One state transition and one event per idempotency key |
| PC-08 | Partner payable posting fails after primary payable calculation | Transaction rolls back partner posting; primary payable remains correct and unchanged |
| PC-09 | Two partner payout workers process the same completed assistance | One partner payable only |
| PC-10 | Partner attempts original delivery completion/cancellation | Denied; no original request state mutation |
| PC-11 | Partner reads details before acceptance or after assistance closure | Exact addresses and protected customer details withheld |
| PC-12 | Unauthorized support staff selects candidate or edits compensation | Denied and security-audited |
| PC-13 | Partner tries guessed assistance/request UUID belonging to another courier | Denied without existence or address leakage |
| PC-14 | Original request becomes terminal while partner is active | Assistance is closed/settled by one server transaction; no orphan active row |

## 9. Test execution boundary

These are acceptance contracts, not evidence of passing tests. Executable database tests require the Marsool schema and RPCs to exist in a disposable PostgreSQL/Supabase environment. Do not invent table names or run speculative SQL against production. Once the isolated schema is approved, each PC case must be implemented with independent database sessions and deterministic synchronization barriers; sequential SQL alone does not prove race safety.

## 10. Release gate

Do not enable partner assistance until:
- role and address isolation tests pass;
- support permission tests pass;
- compensation acceptance and immutable snapshot tests pass;
- concurrent acceptance and terminal-state races pass;
- partner and primary finance postings are independently idempotent and atomic;
- browser/API tests prove address masking before acceptance and after closure;
- real-device tests validate notifications and task handoff behavior.
