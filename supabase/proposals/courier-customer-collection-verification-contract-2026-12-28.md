

## Existing delivery-code implementation audit (2026-12-28)

Repository inspection found an existing customer handoff-code flow in `supabase/migrations/20261206010000_courier_private_handoff_proofs.sql`:

- `public.delivery_handoff_codes` stores the code hash, assignment source/id, courier user, requester user, expiry, and used timestamp.
- `public.submit_delivery_handoff_proof(..., p_confirmation_code, ...)` is called by the authenticated assigned courier. It checks the 6-digit code hash, requester identity, expiry and one-time use, then stores proof and changes the assignment to `delivered` in the same function.
- Therefore this existing mechanism is a **customer-issued handoff code presented by the courier**, not a customer-authored confirmation action. It is useful evidence that the customer supplied the code, but it does not prove the exact cash amount or payment channel.
- The function currently transitions to delivered immediately after handoff proof. A collection-verification gate must be integrated before that status update for food orders; it must not be implemented as a second unrelated post-delivery RPC.
- Existing proof also requires recipient name, photo, signature and GPS. Preserve these checks and the current one-time code/expiry protections.

The order-item snapshot schema in `supabase/migrations/20261213143635_restaurant_order_items_snapshots.sql` stores item quantities and line totals. It does not, by itself, establish the customer's final amount due, actual amount received, or collection channel. A separate immutable checkout/collection snapshot remains necessary.

The group supervisor source is `courier_zone_groups.supervisor_user_id`, with group membership in `courier_zone_group_members`; the scoped supervisor attendance RPC filters by the assigned supervisor. The approval implementation must bind to the existing group/assignment relation and must not change it. A new supervisor approval role must not be guessed from generic company staff membership.

### Consequence for the two approved methods

- The existing code path can be adapted as the customer-code evidence path only if the server verifies the correct delivery and binds the code event to the immutable amount snapshot. The courier is the submitter of the handoff proof; the customer is the source of the secret code. Do not label the courier as the customer actor.
- The supervisor path remains a separate pending declaration and explicit supervisor decision.
- When both methods are enabled, they remain alternatives. A mismatch or an exception should route to supervisor review; do not require both methods for every order.

These findings narrow the implementation path but do not remove the blockers above. No executable migration was created and no production behavior was changed.
