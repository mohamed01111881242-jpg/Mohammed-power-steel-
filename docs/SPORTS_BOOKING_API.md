# Sports Booking API — draft contract

This contract describes the SQL migration on the review branch only. It is not a live API until the migration is reviewed, applied to the correct Maaref database, and integration-tested.

## Roles

- **Anonymous/customer discovery:** can read approved, active facilities, active courts, hours, and public price rules. The availability RPC exposes free intervals only; it never returns customer identities or booking details.
- **Customer:** authenticated user. Can request a slot, list their own bookings, and cancel their own requested/confirmed booking.
- **Facility owner:** authenticated user who owns the facility. Can manage their facility, courts, opening hours, prices, and blackout windows; can list bookings for their own facility and confirm/reject requests.
- **Platform admin:** can read pending facility records and approve/unapprove a facility through the admin RPC.

## Public discovery

### Tables
- `sports_facilities`: public rows are restricted to `is_active=true AND is_approved=true`.
- `sports_courts`, `sports_court_hours`, `sports_court_pricing`: only active rows belonging to an active, approved facility are public.
- `sports_court_blackouts`: private to the facility owner; blackouts are applied by the availability and create-booking RPCs.

### Availability RPC
```sql
select * from public.sports_get_court_availability(
  p_court_id := '<court UUID>',
  p_date := date '2027-01-05'
);
```
Returns `starts_at`, `ends_at`, `amount`, and `currency`. Starts are generated on a 30-minute grid. Durations are 30, 60, 90, 120, 150, or 180 minutes. Results omit past slots, active bookings, and blackout windows. Interpret timestamps in the client as ISO timestamps; the database builds local slots in `Africa/Cairo`.

## Customer booking

### Create request
```sql
select public.sports_create_booking(
  p_court_id := '<court UUID>',
  p_starts_at := '<ISO 8601 timestamp with offset>'::timestamptz,
  p_ends_at := '<ISO 8601 timestamp with offset>'::timestamptz,
  p_customer_note := 'Optional note'
);
```
Authentication is required. The server rechecks facility approval, court activity, owner identity, opening hours, half-hour start boundary, duration, price, and blackout windows. It snapshots the amount and inserts a `requested` booking. PostgreSQL's exclusion constraint is the final concurrency guard: only one overlapping active booking can win.

### List my bookings
```sql
select * from public.sports_list_my_bookings();
```
Returns only bookings where the signed-in user is the customer or owns the facility. It includes an `is_customer` boolean for the current caller and never returns the customer's auth UUID.

### Cancel
```sql
select public.sports_customer_cancel_booking(
  p_booking_id := '<booking UUID>',
  p_note := 'Optional reason'
);
```
Only the customer who created the booking can cancel it, and only before its start time. Cancellation changes the status and frees the interval.

## Facility owner actions

### List
Use `sports_list_my_bookings()`; it returns bookings for the owner’s own facilities and the customer’s own bookings, never another facility’s bookings. The result contains no customer auth UUID.

### Decide
```sql
select public.sports_owner_update_booking(
  p_booking_id := '<booking UUID>',
  p_status := 'confirmed', -- or 'rejected'; 'completed' after end time
  p_note := 'Optional owner note'
);
```
Only the owner of the booking’s facility can decide. A request can be confirmed or rejected only before its start time. A confirmed booking can be marked completed only after its end time.

## Admin review and approval

The admin review queue is available only to platform admins:

```sql
select * from public.sports_admin_list_facilities();
```

```sql
select public.sports_admin_set_facility_approval(
  p_facility_id := '<facility UUID>',
  p_approved := true
);
```
Only a user present in `public.platform_admins` can call this. New facilities are unapproved by default; owners cannot self-approve on insert or update.

## Booking lifecycle

| Status | Holds interval | Who can cause it |
|---|---:|---|
| `requested` | Yes | Customer creates |
| `confirmed` | Yes | Facility owner |
| `rejected` | No | Facility owner |
| `cancelled` | No | Customer |
| `completed` | No | Facility owner, after end time |

Pending requests do not expire automatically in this draft; the owner must confirm/reject or the customer must cancel. Booking events are queued for in-app/push notification by the notification migration; actual background push delivery still requires the VAPID secrets and scheduled dispatcher described in `docs/NOTIFICATIONS_SETUP.md`. Payment is not wired. No client may write directly to the booking or event tables.

## Required integration tests before rollout

1. Two authenticated customers concurrently request the same court interval: one succeeds, one receives a conflict.
2. Adjacent intervals succeed.
3. A blackout interval is absent from availability and rejected by create-booking.
4. Closed weekdays return no slots; inactive prices do not appear.
5. Owner cannot approve their own facility, change its owner, or act on another owner's booking.
6. Customer cannot list/cancel another customer's booking.
7. Anonymous clients can call availability but cannot read booking rows or customer information.
8. Rejected/cancelled bookings release the interval; completed bookings cannot be marked before the end.
9. Changing a price after a booking does not alter its stored amount.
10. Audit events record creation and every status transition.

## Release gate

Do not apply this migration to the Maaref production database until the user explicitly authorizes the correct database, migration order is checked against the actual migration ledger, and a clean temporary PostgreSQL run plus RLS/concurrency integration tests pass.
