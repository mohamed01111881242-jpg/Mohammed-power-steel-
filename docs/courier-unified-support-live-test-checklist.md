# Courier unified support — live acceptance checklist

Status: prepared for the Maaref Supabase environment. This checklist is not evidence that live tests have run.

## Preconditions

- [ ] Confirm the target Supabase project is the dedicated Maaref project. Never use the `mawedak-pharma` project for Maaref.
- [ ] Confirm the unified support migrations are applied in order:
  - `20261213170000_unified_support_ticketing_and_assignment.sql`
  - `20261213183000_link_support_cases_to_authorized_orders.sql`
  - `20261213183300_allow_couriers_to_link_assigned_deliveries_to_support.sql`
- [ ] Confirm an active support agent exists with `support.read` and the `delivery` department, plus the authorized support supervisor/admin account.
- [ ] Use dedicated test accounts and non-sensitive dummy messages. Do not use real patient, prescription, or customer data.

## Courier-to-support flow

- [ ] Sign in as a test courier and create a new support request from `courier.html`.
- [ ] Verify the created case has sector `courier` and is routed to department `delivery`.
- [ ] Verify the courier sees only their own courier-sector cases in the unified list.
- [ ] Verify the eligible active delivery support agent receives/claims the case according to the configured assignment workflow.
- [ ] Sign in as the assigned agent in `support.html`; verify the case appears in the agent's queue.
- [ ] Reply as the assigned agent; verify the courier receives the reply in the matching conversation.
- [ ] Reply as the courier; verify the agent sees the reply and the case status remains consistent.
- [ ] Verify refresh/reopen preserves the conversation and that no duplicate case is created by reopening it.

## Authorization and privacy

- [ ] Sign in as a different support agent who is not assigned to the case; verify the agent cannot read the case or its messages.
- [ ] Verify an authorized supervisor can access the case according to the supervisor role.
- [ ] Add an internal note as the assigned agent; verify it is not visible to the courier.
- [ ] Verify the courier cannot submit an internal note.
- [ ] Verify a courier cannot list or open another courier's case by changing an identifier.
- [ ] Verify unauthenticated users cannot invoke the support RPCs.

## Legacy compatibility

- [ ] Confirm historical legacy courier tickets still appear to their original courier.
- [ ] Open a legacy ticket and verify its old message history loads.
- [ ] Send a reply to a legacy ticket and verify it is stored and visible through the legacy path.
- [ ] Confirm legacy access has not been broadened to every employee with `support.read`.

## Notifications and background behavior

- [ ] With the courier app/page open, verify a new support reply produces the expected in-app notification.
- [ ] On a supported mobile browser/device, install or enable the PWA if applicable, grant notification permission, and test a push notification while the page is in the background.
- [ ] Verify notification sound only where browser/device policies permit it; document any requirement for a user gesture or foreground state.
- [ ] Verify denied notification permission and unsupported browsers fail gracefully without blocking support messaging.

## Evidence to record

For each test, record pass/fail, UTC time, test account role (not email/password), case ID (non-sensitive test data), browser/device, and relevant sanitized error. Never paste access tokens, service-role keys, patient details, or private message contents into the PR.

## Release gate

Do not merge or deploy based on static CI alone. Merge only after the correct Maaref project is confirmed, migrations are verified, all authorization/privacy checks pass, legacy compatibility passes, and the notification behavior is documented. If any authorization check fails, stop and fix it before release.
