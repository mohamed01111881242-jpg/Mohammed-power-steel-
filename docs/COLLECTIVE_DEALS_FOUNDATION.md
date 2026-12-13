# Maaref Collective Deals — Foundation

## Scope
This proposal adds three isolated tables:
- `collective_deals`: the opportunity and its target quantity, city, category, close time, and non-binding budget target.
- `collective_deal_participants`: explicit consent from a customer organization, requested quantity, and a withdrawable participation record.
- `collective_deal_offers`: competing quotes from eligible provider organizations.

## Business rules
1. A deal is created by a customer organization owner/admin/manager.
2. A customer organization joins only after an authenticated member explicitly submits its quantity and consent.
3. One active participation per customer organization and deal. A withdrawn organization may rejoin with a new consent record.
4. Only approved provider organization types can submit one quote per deal.
5. A provider may withdraw its own submitted quote but cannot select itself.
6. Only the organizer can select or reject a submitted quote. A partial unique index allows at most one selected quote.
7. The organizer sees participant details and all submitted quotes. Members of a participating customer organization can see that organization’s participation; participants see only the selected quote. Providers see their own quote. Deal terms freeze after the first active participant joins.
8. Anonymous users can discover open, non-expired opportunities, but cannot join, see participants, or see quotes.
9. No payment, deposit, discount guarantee, purchase order, contract, or binding award is created by this foundation.

## Deliberately deferred
- Atomic join/withdraw/award RPCs and aggregate public counters.
- Automatic target-quantity / minimum-participant status transitions.
- Group chat, payment collection, escrow, invoices, shipping, refunds, and supplier settlement.
- Notifications and mobile push for deal events.
- Admin moderation screens and dispute workflows.

These require separate product and security review. In particular, reaching the target quantity must not be represented as a completed purchase or guaranteed discount.

## Staging validation checklist
- Customer organization owner/admin/manager can create an open deal.
- Non-customer organization and non-manager cannot create a deal.
- Anonymous visitor can read an open, non-expired deal but not closed/cancelled deals.
- Customer member can join with positive quantity and explicit consent.
- Non-customer cannot join; same customer organization cannot have two active participations.
- Participant can withdraw; another organization cannot withdraw it.
- Eligible supplier can submit one offer; customer and unrelated organization cannot.
- Provider can withdraw its own submitted offer but cannot select/reject an offer.
- Organizer can select one offer; second selected offer is rejected by the unique index.
- Organizer can read all participants/offers; participant sees only its own participation and selected offer; provider sees only its own offer.
- Expired deals reject new joins and offers.
- Run Supabase security/performance advisors after staging application.

## Deployment gate
The SQL is a review-only proposal under `docs/proposals/`, not an active migration. The Supabase CLI is not available in this workspace, so no migration was generated with `supabase migration new`. Before implementation, generate the migration with the project CLI, validate it against a staging database, run the security/performance advisors, and obtain explicit approval before any production deployment.


## Additional privacy review
Anonymous catalogue access is column-limited to public opportunity details. The anonymous role must not receive `created_by` or the internal organizer organization UUID. Authenticated organizer workflows retain full row access subject to RLS. This reduces unnecessary identifier exposure but does not replace staging tests.


## Concurrency and transaction safety update
The proposal now includes an invoker-rights trigger that locks the parent deal row before a participant join or supplier offer is inserted, and before an offer is selected/rejected. This serializes those child writes against closing/cancelling the parent deal and against the terms-freeze trigger. The organizer decision policy also rejects awards after a deal is closed or expired. The unique partial index remains the final database guard against two selected offers.

This is still a static design change, not a concurrency test. Staging tests must run two simultaneous sessions for: join vs close, offer submit vs close, two award attempts, and terms edit vs join. The trigger deliberately does not use SECURITY DEFINER; verify the authenticated role has the required SELECT access to the parent deal under RLS in staging.
