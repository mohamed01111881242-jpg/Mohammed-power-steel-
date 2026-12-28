# Marsool authorization matrix and negative-test plan — 2026-12-29

Branch: `feat/automatic-egypt-city-boundaries-2026-12-28`
Base reviewed HEAD: `a765925d8c0f4f276b5a62e94f263a10c632c324`

## Source-trace correction

The canonical migration `supabase/migrations/20261203020000_platform_staff_permissions.sql` DOES define:
- `public.platform_admin_staff`, including its primary key, auth-user foreign keys, permission array check, active flag, grantor, timestamps, and RLS enablement;
- `private.has_platform_permission(text)` as stable SECURITY DEFINER with empty search_path;
- revoke of PUBLIC/anon and execute grant to authenticated for that helper.

The later migration `20261213150113_make_admin_permission_probe_invoker.sql` changes the public permission probe to SECURITY INVOKER and delegates to that private helper. The helper source is therefore no longer an unresolved source gap. The earlier report's statement that its complete source was missing is superseded by this finding.

The earlier source-gap statement is superseded. The exact `public.platform_admins` definition was recovered from `supabase/tests/fixtures/main-replay-bootstrap/20261127172534_subscription_foundation.sql`:
- `user_id uuid primary key references auth.users(id) on delete cascade`;
- `granted_at timestamptz not null default now()`;
- nullable `note text`;
- RLS enabled with no client-facing policies.
A read-only production catalog comparison confirmed the live columns, key and FK shape, absence of policies, and absence of direct anon/authenticated table privileges. This closes the owner-table source gap for the reviewed catalog dimensions; it does not prove immutability against database owners or service-role access.

## Role and permission matrix

| Principal | Identity / scope | Read access | Write / actions | Explicit denials |
|---|---|---|---|---|
| Platform owner | Verified only through the established owner helper and canonical owner record | Platform-wide administration data, contracts, policies, groups, audit | Approve/suspend/terminate contracts; manage groups, shifts and supervisors; set global policies; perform audited administration | Must not be represented as delegated staff; owner identity must not be mutable through staff APIs |
| Platform staff | `platform_admin_staff` active row plus named permission checked through `private.has_platform_permission` | Only data covered by granted permission (and any explicitly scoped Marsool read scope) | Only explicitly granted actions; all privileged changes audited | No implicit owner powers; no contract approval/suspension or financial mutation unless a future explicit permission is defined and tested |
| Company representative | Auth user with current organization membership and authorized company representative role; contract belongs to that organization | Own organization's Marsool contract, versions, company couriers and company-scoped operational summaries | Submit contract/application and permitted company membership requests; maintain own company roster only through approved workflow | Cannot approve own contract, see another company's contract, access platform-wide customer/courier data, or alter platform policy |
| Group supervisor | Active supervisor assignment to a Marsool group, with effective shift/group scope | Assigned group's roster, attendance/presence and operational requests needed for supervision | Group-scoped operational actions explicitly delegated by policy | Cannot administer other groups, alter contract terms, change platform pricing, or access company financial ledgers outside assigned scope |
| Courier | Active Marsool courier profile; company courier additionally requires active Marsool company-contract membership | Own profile, own offers/assignments, current task details, own Marsool balances; company courier sees only contract/company fields needed for own work | Presence, offer response, allowed delivery-state transitions and own evidence through trusted RPCs | No direct ledger writes; no cross-courier data; no other company's contract; no use of Maaref direct-restaurant courier tables |
| Customer | Auth user ID | Own Marsool requests, quotes and delivery status; only public provider/service information | Create/cancel eligible own request and confirm customer-side actions through trusted RPCs | Cannot enumerate other customers' requests, assign couriers, change prices, or write dispatch/finance events |

### Authorization invariants

1. Marsool is a separate data and authorization domain. General `memberships` proves organization relationship only; it does not grant Marsool operating rights.
2. A delivery-company organization remains its existing organization type. Marsool company operation requires a separately approved and active `marsool_company_contracts` record.
3. Company courier membership must reference the applicable Marsool contract and be active at authorization time.
4. A suspended/expired/terminated contract blocks new offers and new dispatches; it does not erase accepted work, historical events, or financial obligations.
5. Supervisor authorization is derived from the active Marsool group assignment, not from legacy `courier_zone_groups` or generic organization membership.
6. Freelance courier authorization is independent of the Maaref direct-restaurant courier path. No Marsool RPC may authorize through `platform_courier_profiles`, `platform_delivery_assignments`, or direct-restaurant wallet/ledger tables.
7. All delivery state changes and financial postings are server-side, idempotent RPC transactions. Client roles receive no direct insert/update/delete grants on dispatch or finance ledgers.
8. Administrative mutations append an event to the Marsool audit stream and, where platform-level administration is involved, to the existing platform audit log. Client direct writes to either audit surface remain denied.
9. The existing `private.is_platform_admin()` owner gate and `private.has_platform_permission(text)` staff gate are distinct. Do not treat a staff permission as owner identity.
10. Do not create privileged Marsool RPCs until the canonical `public.platform_admins` DDL and effective catalog grants/policies are recovered and compared with the disposable replay.

## Required positive tests

- Owner can list and administer Marsool contracts, global policies and groups through owner-only RPCs.
- Active staff with a specific read permission can read only the corresponding approved administration view.
- Company representative can read their own contract and submit an application/change request without activating it.
- Supervisor can read and act on the assigned group only while the assignment is active and within the configured shift rules.
- Active freelance courier can see only their own eligible offers and accepted assignments.
- Active company courier can operate only while both contract and courier membership are active.
- Customer can create and read their own request and see only customer-safe tracking data.
- Each allowed status transition produces exactly one event and, when applicable, exactly one financial posting.

## Required negative / race tests

- Anonymous and ordinary authenticated clients cannot insert, update or delete platform audit rows or Marsool audit/event rows.
- Staff with no Marsool permission cannot call owner-only or staff-only Marsool administration RPCs.
- A staff permission for one domain cannot be used to read or mutate another domain.
- Company A cannot read Company B contract, couriers, requests, assignments, events or ledger, even by guessed UUID.
- A company representative cannot self-approve, self-activate or change an approved contract version.
- Revoking a company courier membership immediately prevents new offers/acceptance; already accepted work and historical ledger rows remain readable only to their authorized parties.
- Suspending a contract concurrently with offer acceptance is serialized: either acceptance commits before suspension under the defined transaction order, or it is rejected; no new assignment can be created after suspension commits.
- A supervisor cannot access another group's presence, shifts, requests or courier balances; revocation removes access immediately.
- A courier cannot read another courier's offers, exact pickup/delivery details, presence, or balances.
- A customer cannot read another customer's request, quote, address, or delivery events.
- Client attempts to change delivery status, assignment owner, pricing, payout, commission, debt, or ledger rows directly are denied.
- Duplicate RPC retries cannot create duplicate assignments, dispatch events, customer charges, courier earnings or platform fees.
- Contract expiry, suspension, membership revocation and group reassignment are tested under concurrent transactions.
- Audit records capture actor, action, target, timestamp, contract/group context and before/after values where applicable; tests assert ordinary clients cannot mutate the records.

## Existing organization and membership RLS review boundary

The baseline schema fixture defines RLS policies for organizations and memberships, including member reads, creator insertion, owner/admin updates, team membership reads and owner-scoped membership insertion/update. This is baseline evidence only. Before Marsool DDL, enumerate every later migration that alters these tables, their policies, constraints and grants, then compare the final disposable replay catalog. Do not assume the baseline policies are the final effective policy set.

## Gate before first Marsool migration

- [x] Recover exact canonical `public.platform_admins` definition and provenance from the original replay fixture.
- [x] Compare the owner table's reviewed columns, primary key, auth FK, RLS, policies and API-role grants against the read-only production catalog.
- [ ] Complete final catalog inventory for organizations and memberships after all migrations, including the current branch guard migration and the exact effective grants/policies.
- [ ] Turn this matrix into executable SQL regression tests for every Marsool role and denied cross-scope access. The platform membership baseline now has executable checks for anonymous reads, direct deletes, identity/role escalation, scoped role changes and guessed cross-organization membership UUIDs; these checks are committed but the latest-head CI run is still pending.
- [ ] Add transaction-level contract-suspension/acceptance and membership-revocation race tests on disposable PostgreSQL.
- [ ] Only then author the first Marsool migration on this feature branch and run the full disposable replay.

## Execution boundary

This is a design and test-plan artifact only. It creates no database objects, performs no production writes, does not merge to main, and does not deploy anything.


## Progress update — 2026-12-29

The platform authorization baseline has moved beyond documentation-only coverage. The disposable SQL diagnostic now checks:
- anonymous membership enumeration returns zero rows;
- authenticated owner direct DELETE attempts do not remove memberships or organizations;
- a guessed membership UUID from another organization cannot be read or managed through the scoped role RPC;
- existing role-guard, identity-change, scoped role assignment and platform-owner behavior remains covered.

The test changes are committed on the feature branch. They are not marked passed until the latest-head disposable workflow completes. No Marsool DDL has been authored or applied.
