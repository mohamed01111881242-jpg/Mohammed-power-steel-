# Maaref Collective Deals — Staging Test Plan

> Staging only. Do not run against production. Use disposable test organizations and accounts.

## Test identities
Create separate authenticated users and organizations:
- Customer A: owner/admin/manager account.
- Customer B: ordinary member account.
- Customer C: unrelated customer organization.
- Supplier A: eligible supplier organization (supplier/workshop/factory/company/etc.) with manager.
- Supplier B: second eligible supplier organization.
- Ineligible provider: organization type not in the allow-list.
- Platform admin: test-only admin identity.
- Anonymous browser session.

## Functional and authorization cases
1. Customer A manager creates a deal with valid title, city, category, target quantity, unit, close time.
2. Ordinary member, supplier, ineligible organization, and anonymous session cannot create a deal.
3. Anonymous session can read only public catalogue columns for open, non-expired deals. Confirm `created_by` and `organizer_organization_id` are not selectable.
4. Anonymous session cannot read participant or offer tables.
5. Customer B joins with positive quantity and explicit consent. Verify the server-generated consent timestamp and user identity cannot be spoofed by client input.
6. Customer C can join the same deal once; Customer B cannot create a second active participation for the same organization.
7. Customer B withdraws its own participation. Another organization cannot withdraw it. Rejoin creates a new consent row and does not rewrite the prior consent record.
8. Supplier A submits one quote. Duplicate quote from the same supplier organization fails. Customer and ineligible organization cannot submit.
9. Supplier A can withdraw its own submitted quote. Supplier A cannot select or reject any quote.
10. Organizer can select one submitted quote and reject another. A second selected quote must fail at the unique index.
11. Verify visibility: organizer sees all participants/offers; each participant organization sees only its own participation and the selected offer; each supplier sees only its own offer; unrelated organizations see neither.
12. Closed, cancelled, and expired deals reject new joins and supplier offers. Closed/expired deals reject award decisions.
13. After the first active participant joins, edits to deal terms fail. Organizer may still close or cancel the deal.

## Concurrency tests — use two independent database sessions
A. Join vs close: run a participant insert and organizer close concurrently. Exactly one serial order must win; no join may be accepted after closure.
B. Offer vs close: run supplier offer insert and organizer close concurrently. No offer may be accepted after closure.
C. Join vs terms edit: run participant insert and organizer terms update concurrently. Either the edit commits first and the join sees the new terms, or the join commits first and the edit is rejected. No mixed state.
D. Two award attempts: two organizer sessions select different offers concurrently. At most one offer ends in `selected`.
E. Two same-organization joins: concurrent join attempts from two members of one customer organization result in one active participation only.

## Evidence to capture
- SQLSTATE and error message for every denied operation.
- Before/after row snapshots for successful join, withdrawal, offer, award, close, and cancel.
- RLS checks using each identity, including anonymous.
- Supabase Security Advisor and Performance Advisor output.
- Confirm no secrets or service-role credentials are used by browser clients.

## Release gate
Do not merge or deploy until all authorization and concurrency cases pass on staging, the SQL has been generated/validated through the project's Supabase CLI migration workflow, and a separate production deployment approval is recorded.
