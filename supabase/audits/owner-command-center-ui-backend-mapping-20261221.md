# Owner Command Center UI-to-Backend Mapping Audit

Date: 2026-12-21  
Branch: `feature/maaref-commercial-platform`  
Reviewed file: `commercial-owner-command-center-preview.html`  
Reviewed blob SHA: `9946c76636421362b5c80da63677d98da9ceab74`

## Executive result

The reviewed HTML is a local preview, not a connected owner application. Static inspection found:

- 120 page sections: 40 primary workspaces and 80 secondary/detail pages.
- 504 `data-action` button instances, which open a generic review-draft modal rather than invoke domain operations.
- No Supabase client initialization, no `.rpc(...)` calls, and no `fetch(...)` calls in this file.
- Four local persistence areas: generic owner drafts, company registry, license registry/events, and finance ledger/audit.
- Sample/demo records are seeded in the company, license, and finance areas.
- The page itself labels the experience as an offline preview and repeatedly says actions are local-only.

Therefore none of the 120 pages can be classified as live-connected based on this file. This is a source-code/static review only; no browser interaction, backend call, database write, RLS test, or end-to-end operation was performed.

## 1. Actual behavior found in the source

### A. Generic owner action modal

The majority of buttons carry `data-action` and are handled by one document-level click listener. The handler opens a generic modal with entity/company, owner, priority, due date, and notes fields.

- Drafts are read/written under `maaref_owner_command_center_drafts_v1`.
- The saved object includes `mode: 'local-preview-only'`.
- “Mark reviewed” changes a local status only.
- Edit, delete, export, and clear operations affect this browser's localStorage only.
- The code does not call an owner RPC, insert an audit record in the database, or check an authenticated owner's permission.

### B. Company registry

Storage key: `maaref-owner-company-registry-v1`.

- Starts with three demo companies (two direct and one reseller).
- Create/edit company details, review toggles, and deletion are local.
- The page explicitly toasts that review status is not operational approval.
- Company detail fields include contract, dates, administrator, products, branches, team, and notes; they are not sent to a tenant/company backend.

### C. License registry

Storage keys:
- `maaref-owner-license-registry-v1`
- `maaref-owner-license-events-v1`

- Starts with demo licenses.
- Create, renew, suspend/restore, and limit changes are local.
- Events are local audit-like entries, not platform audit events.
- The UI explicitly says no real license is issued or changed.

### D. Finance ledger

Storage keys:
- `maaref-owner-finance-ledger-v1`
- `maaref-owner-finance-audit-v1`

- Starts with demo invoice and reseller-commission entries.
- Create, mark settled, void, and commission calculation are local.
- “Settled” is only a local status; no payment, collection confirmation, invoice issuance, or settlement transfer occurs.
- The audit list is local and is not the platform financial ledger or audit log.

### E. Navigation and search

- Page navigation is in-document visibility switching.
- Global search indexes the text and action labels already rendered in the HTML.
- Neither feature loads data from a backend.

## 2. UI workspace inventory and backend mapping status

The file contains 40 primary workspaces, each with two secondary pages. The following are candidate backend mappings based on the existing project schema/migration inventory. They are not evidence of implemented connections in this HTML.

| UI workspace | Candidate backend entities / domain | Current finding |
|---|---|---|
| Home / owner command center | owner dashboard RPCs, audit/events, operational aggregates | Static placeholders; no live KPI query |
| Companies and resellers | `commercial.resellers`, `business_tenants`, `tenant_memberships`, `tenant_organization_links`, `tenant_branches`, `tenant_branding`, `reseller_financial_terms`, `reseller_product_grants` | Local company registry only |
| Products and licenses | `commercial.products`, `product_plans`, `plan_entitlements`, `tenant_licenses`, `license_entitlements`, `subscriptions` | Local license registry only |
| Operations / requests | `service_requests`, offers, delivery and food-order domain | Review drafts only |
| Finance / collections | `invoices`, `collection_reports`, `settlement_records`, `financial_ledger` | Local ledger only |
| Support / tickets | `support_cases`, `support_case_messages`, `support_case_audit`, `support_staff`, `support_assist_sessions`, `support_notifications` | Generic local drafts only |
| Reports / audit | `commercial.audit_log`, owner audit records and reporting RPCs | No live report or audit query |
| Customers / users | `profiles`, `memberships`, `organizations` and relevant account/admin RPCs | No live directory query |
| Providers | organizations, memberships, service/provider profile domain | No live provider query |
| Couriers | courier profiles/presence/assignments and delivery operations | No live courier query |
| Branches | `tenant_branches`, `tenant_organization_links` | No live branch query |
| Service areas | delivery zones/operating-zone entities and service-area rules | No live area query |
| Orders inbox | `service_requests`, offers, food orders, delivery assignments | No live inbox query |
| Order lifecycle | request/offer state transitions and delivery status RPCs | No state-transition call |
| Dispatch | courier dispatch/assignment domain and dispatch RPCs | No dispatch call |
| Live tracking | courier presence/location history and delivery tracking | No live subscription or map feed |
| Incidents | support cases, delivery exceptions, audit records | No live incident query |
| Restaurant operations | restaurant/food-order and linked delivery entities | No live restaurant query |
| Menus | restaurant menu, items, categories and add-ons | No menu query/write |
| Inventory | product availability/inventory domain | No inventory query/write |
| Kitchen | food-order preparation/status domain | No kitchen queue |
| Booking calendar | booking/appointment domain | No live booking query |
| Availability | provider/resource availability and capacity domain | No availability query |
| Cancellations | booking/order cancellation and refund policy domain | No cancellation operation |
| Organizers | sports organizer/company and membership domain | No organizer query |
| Venues | sports venue/field and availability domain | No venue query |
| Tournaments | tournament/league/match domain | No tournament query |
| Teams | team/player/registration domain | No team/player query |
| Subscriptions | `subscriptions`, `subscription_plans`, membership billing domain | No subscription query/write |
| License center | `tenant_licenses`, `license_entitlements` | No license backend call |
| Resellers | `commercial.resellers`, grants and reseller terms | No reseller backend call |
| Contracts | reseller financial terms, contracts and commission configuration | No contract backend call |
| Invoices | `invoices` and related finance entities | No invoice backend call |
| Payouts | settlement records, financial ledger and payout workflows | No payout backend call |
| Support inbox | support cases/messages/audit | No ticket backend call |
| Support permissions | support staff, owner access policies, assist sessions | No permission-management call |
| Notifications | notification center, delivery channels and notification jobs | No notification query/action |
| Campaigns | campaign/offer domain | No campaign query/action |
| Quality | ratings, reviews and quality metrics | No quality query |
| Security audit | `commercial.audit_log`, owner/admin audit and access policies | No security event query |

The above mapping identifies likely target entities only. Exact RPC names, argument contracts, authorization checks, and page-by-page data requirements must be confirmed from the actual migrations/functions before implementation. A similarly named table or RPC is not sufficient proof that a UI action is supported.

## 3. Critical implementation gaps

1. **Authentication context:** this HTML does not establish or validate an authenticated owner session.
2. **Authorization:** no page-level permission gate or server-side permission check is invoked by the UI.
3. **Read paths:** no live reads for companies, products, licenses, requests, support, finance, or audit.
4. **Write paths:** all visible mutations in the inspected modules are localStorage writes.
5. **Audit integrity:** local event arrays are editable browser data, not immutable server audit records.
6. **Operational safety:** dispatch, status transitions, licensing, payouts, and support access are sensitive actions and must use narrowly scoped server-side operations with authorization and audit logging.
7. **Empty/loading/error states:** the preview's placeholders are not connected to real query lifecycle states.
8. **Realtime behavior:** no realtime subscription or live tracking feed is initialized.
9. **Test evidence:** no browser tests or backend integration tests were executed as part of this static review.

## 4. Recommended safe integration order

1. Keep this preview disconnected while the backend contract and RLS/privilege review is completed.
2. Build a read-only owner data adapter in an isolated local/free test environment using synthetic records only.
3. Verify owner identity, tenant boundaries, role/permission checks, RLS behavior, and returned columns before exposing any data in the UI.
4. Connect read-only pages first: owner summary, companies/resellers, products/licenses, operations queues, support, and audit.
5. Add write workflows only after each action has an exact RPC/table contract, server-side permission check, idempotency where relevant, and audit event.
6. Test each action with allowed and denied identities plus cross-tenant negative cases. Do not use production customer data.
7. Keep finance, license suspension, company approval, dispatch reassignment, and support impersonation/assist as separately gated sensitive operations.

## 5. Scope and safety

- No application code was changed in this audit.
- No Supabase production data, schema, RLS policy, grants, or migration was changed.
- No paid Supabase branch or environment was created.
- No workflow was manually dispatched.
- No branch was merged into `main`.
- The audit does not claim that the candidate backend entities are all present, correctly permissioned, or safe for this UI; those require the separate schema/RLS/function review and isolated runtime tests.

## Conclusion

The owner command center is currently a broad UI prototype with local draft workflows. Its 120 pages are not 120 functioning backend modules. The first implementation milestone should be a verified read-only owner dashboard and company/license directory in an isolated environment, not enabling all buttons as CRUD at once.
