# Courier schema catalog details

Captured read-only from Supabase project `al-maaref-platform` on 2026-12-20.
This is catalog evidence, not a generated or executable migration. No production writes were performed.

## Core platform relations: columns and defaults

### platform_courier_profiles
- user_id uuid NOT NULL
- display_name text NOT NULL
- phone text NOT NULL DEFAULT ''
- vehicle_type text NOT NULL DEFAULT ''
- service_areas text[] NOT NULL DEFAULT '{}'
- approval_status text NOT NULL DEFAULT 'pending'
- reviewed_by uuid NULL
- reviewed_at timestamptz NULL
- review_note text NOT NULL DEFAULT ''
- created_at timestamptz NOT NULL DEFAULT now()
- updated_at timestamptz NOT NULL DEFAULT now()

### platform_courier_presence
- user_id uuid NOT NULL
- is_available boolean NOT NULL DEFAULT false
- current_latitude double precision NULL
- current_longitude double precision NULL
- current_city text NULL
- location_permission text NOT NULL DEFAULT 'unknown'
- last_seen_at timestamptz NOT NULL DEFAULT now()
- updated_at timestamptz NOT NULL DEFAULT now()

### platform_courier_response_metrics
- user_id uuid NOT NULL
- response_score numeric(5,2) NOT NULL DEFAULT 100
- missed_offers integer NOT NULL DEFAULT 0
- late_seconds_total bigint NOT NULL DEFAULT 0
- updated_at timestamptz NOT NULL DEFAULT now()

### platform_courier_operating_hours
- user_id uuid NOT NULL
- weekday smallint NOT NULL
- opens_at time NOT NULL DEFAULT '09:00'
- closes_at time NOT NULL DEFAULT '02:00'
- is_off boolean NOT NULL DEFAULT false
- timezone text NOT NULL DEFAULT 'Africa/Cairo'
- updated_at timestamptz NOT NULL DEFAULT now()

### platform_courier_leave_requests
- id uuid NOT NULL DEFAULT gen_random_uuid()
- courier_user_id uuid NOT NULL
- request_type text NOT NULL
- starts_at timestamptz NOT NULL
- ends_at timestamptz NOT NULL
- reason text NOT NULL DEFAULT ''
- status text NOT NULL DEFAULT 'pending'
- reviewed_by uuid NULL
- reviewed_at timestamptz NULL
- review_reason text NOT NULL DEFAULT ''
- created_at timestamptz NOT NULL DEFAULT now()

### platform_courier_wallet_ledger
- id uuid NOT NULL DEFAULT gen_random_uuid()
- courier_user_id uuid NOT NULL
- delivery_request_id uuid NULL
- entry_type text NOT NULL
- amount_egp numeric(12,2) NOT NULL
- status text NOT NULL DEFAULT 'pending'
- description text NOT NULL DEFAULT ''
- created_at timestamptz NOT NULL DEFAULT now()

### platform_courier_payout_requests
- id uuid NOT NULL DEFAULT gen_random_uuid()
- courier_user_id uuid NOT NULL
- amount_egp numeric(12,2) NOT NULL
- note text NOT NULL DEFAULT ''
- status text NOT NULL DEFAULT 'pending'
- reviewed_by uuid NULL
- reviewed_at timestamptz NULL
- review_note text NOT NULL DEFAULT ''
- paid_at timestamptz NULL
- created_at timestamptz NOT NULL DEFAULT now()

### platform_delivery_assignments
- id uuid NOT NULL DEFAULT gen_random_uuid()
- delivery_request_id uuid NOT NULL
- courier_user_id uuid NOT NULL
- status text NOT NULL DEFAULT 'offered'
- offered_at timestamptz NOT NULL DEFAULT now()
- responded_at timestamptz NULL
- picked_up_at timestamptz NULL
- delivered_at timestamptz NULL
- updated_at timestamptz NOT NULL DEFAULT now()

### platform_delivery_dispatch_attempts
- id uuid NOT NULL DEFAULT gen_random_uuid()
- delivery_request_id uuid NOT NULL
- assignment_id uuid NOT NULL
- courier_user_id uuid NOT NULL
- attempt_number integer NOT NULL
- offered_at timestamptz NOT NULL DEFAULT now()
- expires_at timestamptz NOT NULL DEFAULT now() + interval '45 seconds'
- responded_at timestamptz NULL
- outcome text NOT NULL DEFAULT 'offered'

### platform_delivery_events
- id uuid NOT NULL DEFAULT gen_random_uuid()
- assignment_id uuid NOT NULL
- actor_user_id uuid NULL
- event_type text NOT NULL
- details jsonb NOT NULL DEFAULT '{}'
- created_at timestamptz NOT NULL DEFAULT now()

## Core constraints observed

- Profiles: PK(user_id), FK user_id -> auth.users ON DELETE CASCADE, reviewed_by -> auth.users; approval_status in pending/approved/suspended/rejected.
- Presence: PK(user_id), FK user_id -> auth.users ON DELETE CASCADE; latitude/longitude must both be null or both present; coordinate ranges validated; location_permission in unknown/granted/denied/disabled.
- Response metrics: PK(user_id), FK user_id -> auth.users ON DELETE CASCADE; response_score 0..100; missed_offers and late_seconds_total >= 0.
- Operating hours: PK(user_id, weekday), FK user_id -> auth.users ON DELETE CASCADE; weekday 0..6.
- Leave requests: PK(id), FK courier_user_id -> auth.users ON DELETE CASCADE; ends_at > starts_at; request_type in planned_leave/emergency_leave/temporary_pause; status in pending/approved/rejected/cancelled.
- Wallet ledger: PK(id), FK courier_user_id -> auth.users ON DELETE CASCADE; delivery_request_id -> service_requests ON DELETE SET NULL; entry_type in earning/bonus/adjustment/deduction; status in pending/approved/paid/reversed.
- Payout requests: PK(id), FK courier_user_id -> auth.users ON DELETE CASCADE; reviewed_by -> auth.users; amount_egp > 0; status in pending/approved/rejected/paid.
- Delivery assignments: PK(id), UNIQUE(delivery_request_id), FKs to service_requests (cascade) and auth.users (restrict); status in offered/accepted/declined/heading_to_pickup/picked_up/heading_to_customer/delivered/failed.
- Dispatch attempts: PK(id), UNIQUE(delivery_request_id, attempt_number), UNIQUE(delivery_request_id, courier_user_id); FKs to assignments, service_requests and auth.users; attempt_number > 0; outcome in offered/accepted/rejected/no_response/cancelled.
- Delivery events: PK(id); FKs assignment_id -> platform_delivery_assignments ON DELETE CASCADE and actor_user_id -> auth.users.

## Indexes observed

- Profiles: approval_status.
- Presence: (is_available, last_seen_at DESC).
- Leave: (courier_user_id, status, starts_at, ends_at).
- Payout: (status, created_at DESC).
- Assignments: (courier_user_id, status), plus unique delivery_request_id.
- Dispatch attempts: (delivery_request_id, attempt_number DESC), plus unique (delivery_request_id, attempt_number) and unique (delivery_request_id, courier_user_id).
- Other core indexes are their primary-key indexes.

## Additional dependency tables

The catalog query also returned exact column/default details for:
- courier_zone_groups (9 columns)
- courier_zone_group_members (3)
- courier_operating_zones (8)
- courier_operating_hours (10; company-courier hours, distinct from platform_courier_operating_hours)
- courier_start_assignments (15)
- courier_start_attendance (10)
- courier_start_reminder_log (5)
- admin_courier_location_history (8)
- courier_monitoring_events (15)

Their detailed constraints/indexes were retrieved separately. The company-courier hours table has a composite FK to memberships(organization_id,user_id), while the platform operating-hours table is keyed by (user_id,weekday). These similarly named tables must not be conflated.

## Known unresolved items

1. This inventory does not yet include the complete DDL for all dependency tables.
2. The exact full RLS policy set and grants have not been reconstructed for every table.
3. RPC bodies and private helper dependencies still need a complete dependency-ordered export.
4. No disposable local PostgreSQL/Supabase runtime is available in the current execution container (docker, supabase CLI, psql and pg_dump were not found). Therefore no local replay or PASS/FAIL database assertion was run here.
5. A repository deployment run succeeded after the inventory commit, but it is only a preview deployment, not a database replay or security test.

## Safe next step

Recover the remaining dependency-table definitions and the exact trigger/RPC dependency graph, then arrange an isolated CI bootstrap that creates the schema in dependency order. Do not turn this evidence into an executable migration until every object and privilege has been reconciled.
