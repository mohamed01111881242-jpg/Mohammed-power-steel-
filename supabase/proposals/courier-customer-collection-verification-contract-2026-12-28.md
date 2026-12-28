# Courier customer-collection verification — isolated implementation contract

Date: 2026-12-28
Status: implementation contract only; not a migration and not enabled in any environment.

## Owner-approved policy

Maaref administration controls collection verification per delivery company. The supported policy modes are:

- `customer_code_only`
- `courier_then_supervisor_only`
- `both`

When `both` is enabled, administration selects the default method and may allow the courier to choose from the enabled methods on an order. The default is not a financial authorization. The server must validate the chosen method against the immutable order snapshot.

## Required data model for isolated implementation

### Company policy (mutable, versioned)

One active policy per delivery company and service scope. Required fields:

- delivery-company organization id
- scope key (initially `all`; narrower scopes only after their routing semantics are verified)
- allowed methods
- default method
- monotonically increasing policy version
- updated_by / updated_at

Only a platform administrator may change policy. A company supervisor cannot widen or alter policy. Reject empty method sets and reject a default that is not in the allowed set. Record every policy revision in an append-only audit history.

### Per-delivery snapshot (immutable)

When collection verification begins, persist:

- delivery request id (unique)
- courier company organization id and assigned courier id
- policy version and allowed methods copied from the applicable policy
- selected method
- snapshot timestamp and initiating actor

A later policy update applies only to verification snapshots created after that update. It must not rewrite a pending/in-flight order.

### Collection evidence (append-only)

Keep evidence separate from delivery status proof and separate from all three courier balances.

For `customer_code`:
- Validate the code server-side against the exact delivery and customer-facing order.
- The courier must not be able to submit or approve the customer's code as the customer.
- Record successful verification actor/channel and timestamp.
- Bind the confirmed amount to an authoritative immutable checkout amount/collection snapshot. A delivery code alone is not proof of an arbitrary cash amount.
- If actual amount differs from the authoritative amount, block automatic posting and require the supervisor-review path.

For `courier_supervisor`:
- Courier submits actual amount, collection channel, delivery id, and idempotency key.
- Submission state is pending and causes no balance movement.
- Only the supervisor explicitly assigned to the courier's group/company scope, with the required approval permission, may approve or reject.
- Approval records reviewer, organization, timestamp, approved amount, and reason/adjustment. Rejection requires a reason and leaves all balances unchanged.
- Never infer the approver from the courier's current company membership; preserve and validate the existing group supervisor assignment.

## Settlement gate

The delivered transaction may post customer collection and remittance debt only if the selected method has final valid evidence:

- customer-code method: customer-side code verification succeeded and amount matches the immutable order collection snapshot; or
- supervisor method: supervisor approved the courier declaration and amount.

Pending, rejected, expired, duplicate-conflicting, amount-mismatched, or policy-disallowed evidence blocks the corresponding financial posting. Delivery proof and collection proof remain two distinct facts.

The settlement transaction must preserve:
- three separate balances (custody debt, remittance debt by exact creditor, and withdrawable earnings)
- existing restaurant-confirmed payment gate
- 85% courier / 10% company / 5% platform delivery-fee allocation, without an extra 15% deduction from the courier's 85%
- independent treatment of the 2 EGP per-unit fee and 4 EGP fixed per-order incentive until their authoritative calculation sources are verified
- separate four-tier campaign awards requiring the existing admin approval flow
- delivery group, supervisor, shift-start location, and shift-start time assignments

## Isolated PostgreSQL regression acceptance matrix

1. Platform admin can set each supported policy mode for a valid delivery company.
2. Non-platform admin cannot create or change policy.
3. Empty allowed methods and a default outside the allowed set are rejected.
4. Company A policy cannot be read or changed by Company B supervisor.
5. A delivery snapshot captures policy version, allowed methods, selected method, company, and assigned courier.
6. Changing company policy after snapshot creation does not change the existing snapshot.
7. A method not in the snapshot's allowed methods is rejected server-side.
8. Customer-code verification cannot be submitted as a courier-authored customer confirmation.
9. Invalid, expired, wrong-delivery, reused, or mismatched-amount code is rejected.
10. Courier declaration remains pending and all three balances remain unchanged before supervisor approval.
11. Assigned supervisor can approve/reject only their scoped company's pending declaration; unrelated supervisor and courier self-approval are denied.
12. Rejection requires a reason and leaves balances unchanged.
13. Supervisor approval is idempotent; concurrent retries create one final evidence record and one financial posting.
14. Customer code success and supervisor approval are alternative methods when both are enabled; the system does not require double approval unless a future explicit owner decision changes this.
15. If a verified amount differs from the immutable amount, automatic settlement is blocked and routed to supervisor review.
16. Delivery completion without final collection evidence cannot post collection/remittance debt.
17. Delivery completion with valid evidence posts once; transaction failure rolls back status and every financial entry.
18. Existing restaurant payment confirmation, privacy gate, and handoff behavior continue to pass.
19. Group membership, assigned supervisor, shift-start location, radius, and start time are unchanged by policy or collection operations.
20. The delivery fee split remains exactly 85/10/5 and no additional 15% is deducted from courier earnings.

## Explicit blockers before executable migration

Do not turn this contract into a production migration until the isolated fixture can use the actual schema for:
- customer delivery-code generation, secure storage, expiry, retry and verification actor identity;
- the authoritative immutable customer amount and collection channel snapshot;
- how a courier group and its assigned supervisor map to a delivery assignment at approval time;
- existing platform-admin and supervisor permission functions, including any delegated approval permission;
- current restaurant payment confirmation proposal and actual delivered transition integration.

The above dependencies must be recovered from repository migrations and verified in disposable PostgreSQL. Do not invent table names, columns, code hashes, role names, or RPC signatures. No customer code should be added to login authentication; this is delivery confirmation only.

## Safety boundary

This file is a testable implementation contract, not executable SQL. No production DDL or data write, migration application, release-flag change, main merge, or deployment is authorized by this work.
