# Production RLS overlap review — 2026-12-25

## Scope and safety
Read-only catalog inspection of the live Supabase project. No DDL, DML, grants, policy edits, or configuration changes were executed. This review classifies the 24 "multiple permissive policies" performance findings by their current predicates. It does not treat the linter warning as proof of an authorization vulnerability.

## Findings reviewed

### Intentional access unions — preserve semantics; optimize only with equivalence tests
- `bus_bookings`: customer, assigned trip driver, platform admin, and staff with `transport.read` are separate read audiences.
- `bus_driver_profiles`: driver self-read, platform admin, and staff with `transport.read`.
- `bus_fare_rules`: active fare rules are readable; platform admin and staff with `transport.read` can also read inactive rules.
- `bus_trip_cases`: reporter, trip driver, platform admin, and staff with `transport.read`.
- `bus_trips`: open/full trips are public to authenticated users; assigned driver, platform admin, and transport staff also read.
- `bus_waitlist`: customer, trip driver, and platform admin each read their own operational scope.
- `city_service_requests`: request owner and platform admin.
- `courier_support_messages`, `courier_support_tickets`: courier ticket owner and staff with `support.read`.
- `delivery_service_areas`: active areas of listed delivery companies are public; company owner/admin/manager membership grants management access.
- `marketplace_products`: public active/available products, organization members, and platform admins have distinct read paths; UPDATE is split between organization managers and platform moderation.
- `marketplace_promotions`: public active/current promotions, organization members, and platform admins have distinct read paths; UPDATE is split between organization and platform moderation.
- `negotiation_ai_policies`: organization members read; organization owner/admin write.
- `organization_operating_hours`: public-listed organizations and organization owner/admin/manager audiences read.
- `organizations`: listed directory rows and organization members/platform admins read.
- `platform_ad_campaigns`: active campaign public reads and platform-admin management.
- `platform_feature_controls`: public read plus platform-admin management. Table columns are only `feature_key`, `enabled`, `message`, `updated_by`, `updated_at`; anonymous role has SELECT only. Review whether exposing all feature-control keys/messages and updater UUIDs is intended before changing this public read policy.
- `provider_reviews`: approved reviews are public; reviewer reads own; platform admins moderate and read pending.

## Specific cautions
1. `platform_feature_controls_public_read` has predicate `true`, and `anon` has SELECT on the table. Read-only inspection confirmed the current five rows are generic feature flags only (bus_service, city_requests, delivery_orders, maintenance_mode, marketplace_requests), each containing an enabled boolean and generic Arabic status message. updated_by is null for all rows. anon has SELECT only; it has no INSERT, UPDATE, or DELETE. No personal, tenant, credential, or internal staff data was observed. The public read appears consistent with client feature gating; retain it for now and revisit if sensitive metadata is added.
2. Several transport/support tables combine a platform-admin predicate with a staff permission predicate. PostgreSQL permissive policies OR together; this is an access union. Any consolidation must preserve owner/admin, staff, driver, customer, and public paths exactly.
3. Public SELECT policies on `organizations`, `organization_operating_hours`, `marketplace_products`, `marketplace_promotions`, `provider_reviews`, and `delivery_service_areas` expose only rows allowed by RLS, but RLS is row-level, not column-level. Review table grants/views separately if any columns are not intended for public display.

## Recommendation
- Do not bulk-merge or drop these policies to silence the performance lint.
- First confirm the public `platform_feature_controls` contract and review column grants on public-facing tables.
- If optimizing, write per-table truth-table tests for each audience and compare before/after query plans. Keep current live policies unchanged until those tests pass in an isolated database.

## Status
24 findings inspected. No direct unintended access path established from these policy predicates alone. One explicit public-data contract question remains: whether all five `platform_feature_controls` columns and all rows are intended to be anonymously readable.

## Follow-up validation
- Queried current table rows and role privileges: five generic feature flags; anonymous SELECT only; no anonymous write privileges.
- Current public exposure is limited to the intended feature-state contract. No policy change is recommended.

## Additional RLS-no-policy cross-check
A separate catalog query across all schemas counted 98 RLS-enabled base tables with no policies (the Supabase security advisor reports 73 in its advisor scope). The six tables with direct anon/authenticated table grants were all in the managed `storage` schema (`buckets`, `buckets_analytics`, `buckets_vectors`, `s3_multipart_uploads`, `s3_multipart_uploads_parts`, `vector_indexes`). Two managed storage tables expose write grants at the SQL privilege layer, but RLS has no policies, so row access is denied by default. Do not change Supabase-managed Storage grants or policies as part of this application audit; validate through Storage API semantics if a concrete issue appears.
