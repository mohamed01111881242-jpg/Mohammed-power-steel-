# Courier shift reminder scheduler — implementation status (2026-12-09)

## Branch implementation
- Branch: `feature/maaref-ai-workforce-free`
- SQL implementation draft: [MAAREF_COURIER_SHIFT_REMINDER_SCHEDULER_DRAFT.sql](./sql/MAAREF_COURIER_SHIFT_REMINDER_SCHEDULER_DRAFT.sql)
- The draft schedules server-side notifications for T-30, T-10, shift start, +5 minutes, and +15 minutes.
- It uses the existing `maaref_notifications` unique key `(user_id,event_key)` for idempotency and existing `maaref_notification_jobs.next_attempt_at` for due-time delivery.
- It sends the initial reminders to the assigned courier; +5 and +15 escalation recipients are limited to company owner/admin/manager memberships or platform admins.
- Attendance insertion cancels pending reminders for that assignment/date. Assignment schedule changes or deactivation cancel pending reminders for the assignment.
- The scheduler draft is not deployed or applied to production. It needs staging SQL validation, then a migration-history reconciliation before any production application.

## Live checks performed
- `maaref_notification_jobs`: 18 pending jobs (9 push, 9 WhatsApp).
- `maaref_push_subscriptions`: 0 device subscriptions at the time of check.
- `courier_start_assignments`: 0 active assignments for the current Cairo work date.
- `maaref_notification_jobs.claimed_at`: column is absent in the live schema.
- Vault metadata: project URL secret is present (length 40); service-role secret is only length 25, so the existing minute cron's guard does not pass. Secret values were not read or exposed.

## Delivery blockers — do not mark live yet
1. The deployed dispatcher code reads/writes `claimed_at`, but the live jobs table does not have that column. This schema/code mismatch must be reconciled before dispatcher execution can be trusted.
2. The minute cron is gated by a service-role secret length check; the current stored value is too short. Fix the Vault entry privately in Supabase Dashboard; never paste the service-role key into chat.
3. No courier device is currently subscribed to push. A courier must sign in on HTTPS Chrome, grant notification permission, and activate push on that device.
4. There are no active courier start assignments today, so a real schedule run cannot yet be demonstrated against an active shift.
5. WhatsApp remains conditional on a valid consented preference, Meta Cloud API credentials, and an approved template.

## Safe next sequence
1. Reconcile migration history and live schema without running guessed `db push`, baseline, or migration repair commands.
2. Validate this SQL in a disposable/staging database matching the inspected production table definitions.
3. Reconcile the dispatcher lease implementation with the actual `maaref_notification_jobs` columns; do not blindly add columns in production.
4. Install the scheduler as a separate minute cron only after staging validation; keep dispatch and scheduling separate.
5. Privately correct the Vault service-role secret, enable a real courier device subscription, create a test assignment, and verify Android Chrome push with the app closed and screen locked.
6. Confirm attendance cancels all future pending stages and verify manager escalation with authorized test accounts.

**Status:** scheduler implementation drafted on the feature branch; production delivery remains blocked and unverified.

## Additional branch-side dispatcher repair
- The dispatcher Edge Function source was updated to remove its dependency on the absent `claimed_at` column.
- It now uses `next_attempt_at` as a 15-minute processing lease: pending jobs are claimed by changing status to processing and setting the lease expiry; expired processing rows are returned to pending.
- This is committed on the feature branch only. The deployed Edge Function remains unchanged until an explicit, reviewed deployment.
- Static source inspection confirms no executable `claimed_at` references remain in the updated function. No Edge Function deployment or end-to-end push test has been performed.

## Latest automated verification
- Static scheduler contract checks now pass in GitHub Actions run [48346864160](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/48346864160).
- The same run passed the notification dispatcher contract and Deno type-check for the updated dispatcher source.
- This is code/static validation only. The scheduler SQL is still a branch-only draft and the updated dispatcher has not been deployed; live push delivery remains blocked by Vault configuration and zero device subscriptions at the last database check.
