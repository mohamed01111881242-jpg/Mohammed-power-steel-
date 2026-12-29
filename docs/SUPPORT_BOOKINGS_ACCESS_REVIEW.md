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
- [x] Backend department-access checks are implemented in the candidate migration and passed isolated positive/negative SQL regression tests. Product-policy choices below remain separate.
- [x] Candidate migration re-checks current department membership across queue, messages, context, assignment history, reply/status, and transfer/release paths; isolated regression suite passed.
- [ ] Verify no support role can mutate booking, financial, pricing, or account records (requires broader cross-module authorization audit).
- [ ] Live signed-in browser acceptance test with separate owner, supervisor, support-agent, and non-support accounts (isolated browser smoke tests passed; live acceptance remains outstanding).
- [ ] Verify audit records for staff permission changes and ticket assignment changes in a controlled environment.

## Explicitly not done

- No production SQL or migration was applied.
- No staff permissions were granted or changed.
- No support UI behavior was represented as a security boundary.
- No live browser acceptance test was run.


## Source migration recovery and live comparison (2026-12-29)

The repository history has now been located. The original hosted support foundation is archived at `supabase/recovered-migrations/20261213164259_unified_support_ticketing_and_assignment.sql`; it is deliberately outside `supabase/migrations` so it cannot be replayed under a new version. The notification patch is also archived at `supabase/recovered-migrations/20261213170030_notify_requesters_and_agents_of_support_replies.sql`. Later support migrations are present in `supabase/migrations`, including the live-history versions for hiding unassigned cases, department/SLA routing, agent directory, permission semantics, quality metrics, and related-order access.

The current hosted definitions were read with `pg_get_functiondef` and compared with the repository source. The live database contains the later hardened behavior rather than simply the initial recovered baseline:

- `support_list_queue`: live function returns all queue rows only to `support.manage`; a non-manager sees only rows assigned to their own user ID. This matches the later hide-unassigned hardening, not the original recovered foundation's broader unassigned-ticket predicate.
- `support_claim_case`: live function requires `support.manage`, matching the later supervisor-only claim policy.
- `support_transfer_case`: live function checks the target's active support permission and department membership; current assignee or manager can initiate transfer/release.
- `create_support_case`: live function validates the related entity and requester/organization/courier ownership before linking a service request or bus booking; it also routes by department and least-loaded eligible support staff.
- `support_reply_case`: live function includes first-response/SLA updates and notification dispatch; the notification patch is present.
- `support_get_case_context`: live function returns limited related-order label/status only to requester, assignee, or manager.
- `support_get_quality_metrics`: live function counts both resolved and closed cases in the resolution metric.

### Confirmed remaining least-privilege gap

Department membership is checked when selecting a transfer target, and automatic routing selects agents whose `support_departments` include the ticket department (or `all` / `general`). However, `support_list_queue` itself filters a non-manager only by `assigned_to = auth.uid()`; it does not re-check that the current agent still belongs to the ticket's department. If an agent's department membership is removed after assignment, the queue can still return that already-assigned ticket. The message/context/history RPCs authorize by requester, current assignee, or manager and likewise do not independently re-check current department membership. This is a backend authorization gap to resolve before treating department membership as a hard access boundary.

### Verification boundary

- Repository source recovery: completed for the original support foundation and reply-notification patch; later migration files were also located in the canonical migration folder.
- Live function definition comparison: completed for the core support RPCs listed above.
- No production writes, migrations, staff permission changes, or test fixtures were performed.
- Isolated PostgreSQL regression and Playwright/Chromium smoke tests have since passed on commit `e6524aa634a97479de7f1ceb95a24ac811c00b10` (GitHub Actions run `52419463819`). Live signed-in browser acceptance has not run.


## Owner-approved support role policy (2026-12-29)

The owner approved the least-privilege split for ordinary agents:

- Ordinary support agent: can read only assigned tickets within their current authorized department and send public replies.
- Ordinary support agent cannot read internal notes, add internal notes, change ticket status (including setting it to open), resolve, close, claim unassigned work, transfer, or release a ticket.
- Support supervisor/manager: retains queue oversight, internal notes, status management, transfer/release, and escalation actions subject to the existing manager checks.
- Platform owner: manages staff permissions and department assignments.

### Candidate implementation added to PR #79

- The new candidate migration `20261229120000_supervisor_only_support_controls.sql` adds `admin_set_platform_staff_with_departments`, so staff permissions and department scope are saved in one database transaction. The owner-only RPC calls the existing staff permission writer and updates department scopes in the same transaction; invalid input or a later failure rolls back the whole operation.
- `supervisor.html` now uses this single RPC instead of two independent writes, avoiding a half-saved staff record.
- `support.html` hides supervisor-only controls for ordinary agents and submits only public replies with no status change.
- The SQL regression suite now includes negative tests for internal notes, status changes, transfer, invalid department scopes, and positive tests for public replies and supervisor actions.
- The isolated CI workflow applies the candidate migration only to its disposable PostgreSQL database.

### Current verification state

The latest regression run before the most recent test correction failed because the test retained a previous `v_denied=true` value and tested an invalid department with a permission set that intentionally clears department scopes. The test was corrected to reset the flag and submit an invalid department while `support.read` is present. A new CI run was queued on commit `7809ea64f53f875e96d7795fb7e77efe039e63aa`; its final result must be checked before this candidate can be called passing.

No production migration has been applied. Live signed-in acceptance, cross-module authorization review, and audit-log verification remain release gates.
