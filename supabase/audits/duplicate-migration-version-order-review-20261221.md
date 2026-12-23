# Duplicate migration-version ordering review — 2026-12-21

Scope: static review of the four migration files sharing two 14-digit version prefixes on `feature/maaref-commercial-platform`. This is a review artifact only. No migration filename, SQL body, migration history, production object, or database setting was changed.

## Finding

The repository has two duplicate version groups. A migration runner cannot safely treat these as four distinct ordered migrations while their version identifiers collide. The preflight must continue to block replay.

| Version | File | Observed top-level purpose |
|---|---|---|
| 20261206023000 | `courier_delivery_ratings.sql` | Creates rating table and rating submission/summary functions. |
| 20261206023000 | `notify_admins_on_courier_support_replies.sql` | Replaces `reply_courier_support_ticket(uuid,text)` with the admin-notification implementation. |
| 20261206030000 | `courier_demand_insights.sql` | Defines `get_my_courier_demand_insights()`. |
| 20261206030000 | `courier_support_chat_reliability_and_notifications.sql` | Defines support ticket creation and an initial implementation of `reply_courier_support_ticket(uuid,text)`; adds notification-failure isolation. |

## Ordering evidence

### Version 20261206023000

The rating migration defines `courier_delivery_ratings`, `submit_courier_delivery_rating(...)`, and `get_my_courier_rating_summary()`. The notification migration defines only `reply_courier_support_ticket(uuid,text)` in the inspected body. No same-signature object overlap was found between these two inspected files.

This does **not** make the duplicate version safe: the version collision itself remains a migration-history blocker, and both files have dependencies on objects established elsewhere.

### Version 20261206030000

The support-chat migration defines `create_courier_support_ticket(...)` and an initial `reply_courier_support_ticket(uuid,text)`. The separate notification migration at version 20261206023000 also defines that same reply function signature. The later support-chat file's body wraps notification enqueueing in an exception handler; the earlier notification file's body does not.

The support-chat migration therefore appears to be a later replacement for the earlier reply implementation in source intent. That is a cross-version replacement relationship, not permission to reorder or renumber either file without the complete historical migration ledger and all dependent migration references.

Within the 20261206030000 duplicate pair itself, `courier_demand_insights.sql` defines `get_my_courier_demand_insights()`, while `courier_support_chat_reliability_and_notifications.sql` defines the support-ticket functions. No same-signature function collision was found between those two files.

## Safe disposition

1. Keep the replay preflight blocked on both duplicate version groups.
2. Do not rename either file by guessing a timestamp or by relying on alphabetical filename ordering.
3. Recover the authoritative historical migration ledger / applied versions and the original commit or release ordering.
4. Confirm whether the repository's migration runner orders solely by version and whether duplicate versions are rejected before execution.
5. Once historical order is proven, prepare a reviewed renumbering proposal on the feature branch, including all references to the affected filenames/versions and a clean-room replay test.
6. Do not apply this proposal to production or change the production migration ledger.

## Verification limits

This review is based on the checked-in SQL bodies of the four named files. It does not establish the complete dependency graph, the original production application order, or whether these exact bodies were applied in production. No SQL was executed and no database was contacted for this review.
