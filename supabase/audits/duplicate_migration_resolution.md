# Duplicate migration resolution review

Branch reviewed: `feature/maaref-commercial-platform`

Scope: static source review only. No migration files were renamed or edited, no SQL was executed, and no database was contacted.

## Findings

### 1. Duplicate version 20261206023000

Files:
- `20261206023000_courier_delivery_ratings.sql`
- `20261206023000_notify_admins_on_courier_support_replies.sql`

These files do not define the same objects and are not interchangeable.

The ratings migration creates `public.courier_delivery_ratings` and two RPCs:
- `public.submit_courier_delivery_rating(uuid,text,smallint,text)`
- `public.get_my_courier_rating_summary()`

It depends on:
- `public.service_requests`
- `public.delivery_courier_assignments` (company dispatch)
- `public.platform_delivery_assignments` (platform dispatch)
- `private.queue_maaref_notification(...)`

The notification migration replaces `public.reply_courier_support_ticket(uuid,text)`, whose initial definition and support tables are introduced by `20261206013000_courier_support_center.sql`. It depends on `public.courier_support_tickets`, `public.courier_support_messages`, `public.platform_admins`, and `private.queue_maaref_notification(...)`.

### 2. Duplicate version 20261206030000

Files:
- `20261206030000_courier_demand_insights.sql`
- `20261206030000_courier_support_chat_reliability_and_notifications.sql`

The demand-insights migration defines `public.get_my_courier_demand_insights()`. It reads `public.platform_courier_profiles`, `public.memberships`, `public.organizations`, and delivery rows in `public.service_requests`.

The support-reliability migration defines `public.create_courier_support_ticket(...)` again and replaces `public.reply_courier_support_ticket(uuid,text)` again. Its important behavioral change is that notification enqueue failures are caught and converted to warnings, so the support message/ticket operation can still complete. The function body is therefore a later, intentional hardening candidate relative to the earlier notification-enabled reply implementation.

## Ordering assessment

The support center migration `20261206013000_courier_support_center.sql` must precede either later migration that replaces its support RPCs.

For the two 02:30 files, the reviewed definitions are independent at the object-definition level. The ratings migration nevertheless requires both dispatch assignment tables and the notification queue helper to exist.

For the two 03:00 files, the reviewed definitions are independent except that the support-reliability file supersedes the earlier reply RPC from 02:30. Therefore, the support-reliability definition must execute after the 02:30 notification-enhanced reply definition if preserving the final intended behavior is the goal.

A provisional logical sequence is:
1. Existing support center and dispatch/notification foundations.
2. Both 02:30 migrations (their relative order is not material from the reviewed definitions).
3. Demand insights and support-chat reliability at 03:00, with support-chat reliability last among the two 03:00 files.

This is a semantic ordering assessment, not authorization to rename files or proof that the entire historical chain is replayable.

## Remaining blockers before safe renaming or replay

1. The 14-digit duplicate-version collision must be resolved in a controlled change, but changing migration filenames affects migration history and has not been performed.
2. Confirm the exact creation migration and schema for `public.platform_delivery_assignments` and `public.platform_courier_profiles`.
3. Confirm the exact signature and creation point of `private.queue_maaref_notification(...)`, plus its required tables and grants.
4. Review all later definitions/replacements of `reply_courier_support_ticket` and the full chronological chain, not just the four colliding files.
5. The repository setup notes still identify an incomplete historical baseline. Resolving these two duplicate timestamps alone does not make a clean local replay safe.
6. Run the static preflight in its intended CI workflow and inspect its actual run result; no workflow execution is claimed by this report.

## Safety boundary

No production Supabase project, paid branch, production data, RLS policy, grant, or migration was changed. This report is documentation only.
