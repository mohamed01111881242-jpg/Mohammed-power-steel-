# Support access review for the unified bookings hub

Date: 2026-12-29

Scope: read-only review of the live Maaref Supabase function definitions and the `support.html` client on branch `feat/unified-bookings-hub-2026-12-29`. No database writes, migrations, production changes, or merges were performed.

## Current enforcement observed

| Capability | Current enforcement |
|---|---|
| Read own assigned queue | `support_list_queue` allows an authenticated staff user with `support.read`; non-managers are restricted to `assigned_to = auth.uid()`. |
| Read all queue / unassigned tickets | `support_list_queue` allows this only when `support.manage` is true. |
| Claim an unassigned ticket | `support_claim_case` currently requires `support.manage`, despite the UI presenting a claim action in the shared queue. Ordinary `support.read` agents cannot claim. |
| Read messages | `support_get_case_messages` allows the requester, current assignee, or a support manager. Internal notes are visible only to the manager or current assignee. |
| Reply / change status | `support_reply_case` allows the requester, current assignee, or manager. An assigned agent with only `support.read` can set any accepted status, including `resolved` and `closed`, and can add internal notes. |
| Transfer / release | `support_transfer_case` allows the current assignee or manager. The target must be an active support agent with `support.read` and a matching department. An assigned agent can therefore transfer or release their own ticket without `support.manage`. |
| Assignment history | Current assignee or manager only. |
| Related booking context | Requester, assignee, or manager only. Current implementation returns a limited label/status for supported related entities (service request and bus booking). |
| Staff directory | `support_list_agents` requires `support.read` or `support.manage` and returns active support agents' display names and email addresses. |
| Team department changes, quality metrics, overdue escalation | Require `support.manage`. |

All reviewed support RPCs have execute grants for `authenticated`; authorization is enforced inside the functions. Direct table access is blocked by the observed no-direct-access RLS policies on support cases, messages, and assignment history. Do not treat the execute grant alone as authorization.

## Findings that need product decisions / backend work

1. **Claim permission is coupled to supervisor permission.** The ordinary support agent cannot claim an unassigned case. If agents should self-claim, add a distinct backend permission or a carefully constrained claim rule; do not merely expose the button.
2. **Reply and status changes are bundled.** `support.read` plus assignment currently implies reply, internal notes, and status changes through `support_reply_case`. If read-only, reply-only, and resolve/close roles are required, add explicit server-side permission checks and tests before exposing those controls.
3. **Transfer/release is available to the assigned agent.** Decide whether this is intended. If only supervisors may reassign, enforce that in the RPC, not just the UI.
4. **Department restrictions are incomplete for assignment visibility.** Department is checked for transfer targets and stored on staff records, but `support_list_queue` does not filter an agent's assigned tickets by department. Confirm the intended meaning of department membership and enforce it consistently server-side.
5. **Staff emails are returned to every support reader.** Confirm that staff directory email visibility is needed; otherwise return only the minimum fields required by the assignment picker.
6. **The current UI offers status options up to close to every assignee.** This matches the current RPC behavior but may exceed the desired least-privilege policy.

## Recommended least-privilege target (pending owner approval)

- Support agent: read only assigned tickets; reply publicly; add internal notes only if explicitly permitted; request escalation; no price, payment, settlement, customer-account, or booking mutation.
- Booking supervisor: read the support queue for authorized booking domains; assign/transfer/release tickets; resolve/close tickets; view team quality metrics.
- Platform owner: manage staff membership and permissions, audit changes, and retain emergency oversight.
- All booking changes remain in the source booking system and must use that system's own permission checks. A support ticket action must never silently mutate a bus booking, temporary courier booking, price, payout, or settlement.

## Release gates

- [ ] Owner confirms whether agents may claim, transfer, release, resolve, and close tickets.
- [ ] Backend permission model is implemented and tested for each RPC (allowed and denied cases).
- [ ] Department scoping is consistent across queue, message, context, transfer, and assignment operations.
- [ ] Verify no support role can mutate booking, financial, pricing, or account records.
- [ ] Browser acceptance test with separate owner, supervisor, support-agent, and non-support accounts.
- [ ] Verify audit records for staff permission changes and ticket assignment changes.

## Explicitly not done

- No production SQL or migration was applied.
- No staff permissions were granted or changed.
- No support UI behavior was represented as a security boundary.
- No live browser acceptance test was run.
