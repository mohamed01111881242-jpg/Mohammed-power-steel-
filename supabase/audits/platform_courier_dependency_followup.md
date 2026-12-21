# Follow-up dependency and override review

Branch: `feature/maaref-commercial-platform`

Review type: static source inspection of selected migrations and migration directory listing. No SQL execution, no DB connection, no production changes, no migration renames.

## Confirmed foundations

### Notification queue helper

`20261201212143_maaref_notification_center_and_delivery_channels.sql` defines:

`private.queue_maaref_notification(uuid,text,text,text,text,text,jsonb)`

It inserts into `public.maaref_notifications` and is explicitly revoked from PUBLIC, anon, and authenticated. It is intended to be called from privileged server-side functions/triggers. This migration appears earlier than the courier support, rating, and platform dispatch migrations reviewed here.

`20261217034452_complete_notification_event_dispatch.sql` later adds a trigger that enqueues push and WhatsApp delivery jobs for each in-app notification. This is a later notification delivery layer; it does not replace the queue helper signature.

### Platform courier profile

`20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` inserts into `public.platform_courier_profiles` and `public.platform_courier_presence` when registering a platform courier. The reviewed file demonstrates that those tables must already exist before this migration executes, but it does not itself create them.

### Platform delivery assignment

`20261206004138_platform_dispatch_respects_courier_operating_zones.sql` uses `public.platform_delivery_assignments` and `public.platform_delivery_dispatch_attempts`, and calls the notification queue helper. The reviewed file is an implementation/alteration of the platform dispatch flow, not proof of the original table-creation point.

The original creation migration for `platform_delivery_assignments`, `platform_delivery_dispatch_attempts`, `platform_courier_profiles`, and `platform_courier_presence` was not positively identified in this pass. This remains a hard blocker for declaring the migration chain dependency-complete.

## Courier support reply override chain

The source review confirms the following progression:

1. `20261206013000_courier_support_center.sql` creates the courier support tables and initial `reply_courier_support_ticket(uuid,text)` implementation.
2. `20261206023000_notify_admins_on_courier_support_replies.sql` replaces that function to notify platform administrators after a courier reply.
3. `20261206030000_courier_support_chat_reliability_and_notifications.sql` replaces it again and wraps notification enqueue in an exception handler, preserving the support reply even if notification enqueue fails.

The 03:00 support migration also replaces `create_courier_support_ticket(...)` and applies the same notification-failure isolation to ticket creation.

The later unified support migrations reviewed (`20261213170000_unified_support_ticketing_and_assignment.sql` and `20261213180000_notify_requesters_and_agents_of_support_replies.sql`) use the separate `support_cases` / `support_case_messages` system. The later courier support read-hardening migration `20261213115500_make_my_courier_support_tickets_invoker.sql` changes grants, policies, and security mode for the list RPC; it does not replace `reply_courier_support_ticket`.

## Duplicate-version ordering recommendation

- The two 02:30 migrations define separate concerns. Their relative order does not appear material based on the inspected definitions, provided both prerequisites exist.
- The 03:00 support-reliability migration should be last among the 03:00 pair because it is the final intended implementation of the support reply and ticket-creation RPCs.
- The 03:00 demand-insights function is separate from that support RPC chain.
- The ratings migration requires both company and platform assignment tables plus the queue helper. The queue helper's defining migration is known; the platform assignment table origin is not yet proven.

This recommendation is limited to the duplicate files and does not establish a complete safe replay order.

## Remaining blockers

1. Positively identify the original creation migrations for the platform courier profile/presence and platform delivery assignment/attempt tables.
2. Inspect their grants, RLS policies, and SECURITY DEFINER dependencies before using them as a local baseline.
3. Complete a dependency scan of all 256 migration files and resolve the historical bootstrap gap documented in the earlier audit.
4. Run the repository's static preflight through its intended CI workflow and inspect the actual result. No CI execution is claimed here.
5. Only after these checks, prepare a separate reviewed change to resolve duplicate migration version prefixes. No filename changes are made in this commit.

## Safety boundary

No Supabase project, production data, RLS policy, grant, or migration SQL was changed. This document is an audit note only.
