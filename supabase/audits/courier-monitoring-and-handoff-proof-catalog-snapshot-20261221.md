# Read-only catalog definition snapshot: courier monitoring and handoff proof — 2026-12-21

## Purpose and limits
This report records a SELECT-only catalog inspection of two production relations whose authoritative CREATE TABLE migration sources have not been located in the development branch. It is a forensic inventory to guide source recovery, not an approved migration and not permission to reconstruct/apply production DDL.

No application rows were selected. No production objects, grants, policies, functions, triggers, or settings were changed.

## public.courier_monitoring_events
- Owner: postgres
- RLS: enabled; FORCE RLS: disabled
- Columns:
  - id uuid NOT NULL DEFAULT gen_random_uuid()
  - user_id uuid NOT NULL
  - courier_source text NOT NULL
  - organization_id uuid NULL
  - group_id uuid NULL
  - event_type text NOT NULL
  - severity text NOT NULL
  - started_at timestamptz NOT NULL DEFAULT now()
  - last_seen_at timestamptz NOT NULL DEFAULT now()
  - resolved_at timestamptz NULL
  - last_latitude double precision NULL
  - last_longitude double precision NULL
  - details text NOT NULL DEFAULT ''
  - metadata jsonb NOT NULL DEFAULT '{}'::jsonb
  - created_at timestamptz NOT NULL DEFAULT now()
- Constraints:
  - primary key (id)
  - user_id -> auth.users(id) ON DELETE CASCADE
  - organization_id -> organizations(id) ON DELETE SET NULL
  - group_id -> courier_zone_groups(id) ON DELETE SET NULL
  - courier_source in ('company','platform')
  - event_type in ('zone_exit','location_stale')
  - severity in ('warning','critical')
- Indexes:
  - unique open-event index over user_id, courier_source, coalesced organization_id/group_id and event_type WHERE resolved_at IS NULL
  - open-event lookup index over user_id, courier_source, event_type, started_at DESC WHERE resolved_at IS NULL
  - primary-key index
- Policies: none observed.
- User triggers: none observed.
- Effective catalog grants in information_schema.role_column_grants showed column privileges for postgres and service_role; no anon/authenticated grants were returned for this relation.

## public.delivery_handoff_proofs
- Owner: postgres
- RLS: enabled; FORCE RLS: disabled
- Columns:
  - id uuid NOT NULL DEFAULT gen_random_uuid()
  - assignment_source text NOT NULL
  - assignment_id uuid NOT NULL
  - delivery_request_id uuid NOT NULL
  - courier_user_id uuid NOT NULL
  - requester_user_id uuid NOT NULL
  - recipient_name text NOT NULL
  - proof_photo_url text NULL
  - signature_text text NULL
  - note text NOT NULL DEFAULT ''
  - latitude double precision NOT NULL
  - longitude double precision NOT NULL
  - verified_at timestamptz NOT NULL DEFAULT now()
  - created_at timestamptz NOT NULL DEFAULT now()
  - gps_accuracy_m double precision NULL
- Constraints:
  - primary key (id)
  - unique (assignment_source, assignment_id)
  - assignment_source in ('company','platform')
  - courier_user_id -> auth.users(id)
  - requester_user_id -> auth.users(id)
  - delivery_request_id -> service_requests(id) ON DELETE CASCADE
  - latitude in [-90,90]
  - longitude in [-180,180]
- Indexes:
  - unique assignment_source/assignment_id
  - primary-key index
  - delivery_request_id, verified_at DESC
- RLS policy delivery_handoff_proofs_participant_read:
  SELECT to authenticated; requester_user_id = auth.uid() OR courier_user_id = auth.uid().
- Trigger:
  BEFORE INSERT delivery_handoff_customer_geofence -> private.enforce_handoff_proof_customer_geofence()
- Column grants observed for authenticated SELECT across all 15 columns, plus postgres and service_role privileges. The exact catalog snapshot should be preserved when comparing a future local replay.

## Source-origin search result
The branch-local GitHub content search (default-branch code search) for:
- courier_monitoring_events
- delivery_handoff_proofs
- CREATE TABLE courier_monitoring_events
- CREATE TABLE delivery_handoff_proofs
returned no matches. Earlier targeted scans of candidate migrations also found no CREATE TABLE source. This is a negative search result, not proof that the original source never existed: GitHub code search may index only the default branch and may omit historical/unindexed branches.

The checked-in platform-courier catalog snapshot contains CREATE TABLE definitions for ten platform-specific core relations, but does not contain either support relation. The function/trigger snapshot references both support relations but contains no CREATE TABLE statements.

## Dependency implications
- courier_monitoring_events references auth.users, organizations, courier_zone_groups and is written by private.capture_courier_geo_monitoring().
- delivery_handoff_proofs references auth.users and service_requests; its insert trigger calls private.enforce_handoff_proof_customer_geofence(). Handoff proof processing also uses Storage objects and extension hashing dependencies described in the dependency-closure report.
- These objects must be recovered together with dependent functions, trigger definitions, policies, grants, and relevant Storage/extension setup. Table columns alone are insufficient.

## Decision
The catalog snapshot materially narrows the unknown schema shape but does not close authoritative source recovery. Do not write a replay migration from this report alone. Continue searching authoritative historical refs/backup/export artifacts or obtain a complete approved schema export, then reconcile exact DDL and transitive dependencies before local replay.
