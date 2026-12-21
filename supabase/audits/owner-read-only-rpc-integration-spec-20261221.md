# Owner Read-Only RPC Contract — Integration Specification

Date: 2026-12-21  
Target branch: `feature/maaref-commercial-platform`  
Source: read-only PostgreSQL function-definition and privilege catalog inspection.

## Safety boundary

This is an integration contract for a future frontend adapter. It is not a live adapter and it does not execute any RPC. No production data rows were read and no production schema, grants, policies, or records were changed.

The existing `commercial-owner-command-center-preview.html` is a standalone static HTML page. No package manifest was found at the repository root, and the page currently has no Supabase client import/initialization. Therefore do not inject an unverified client bundle or add browser credentials directly to the HTML. First identify the actual deployment/build entrypoint and the intended public Supabase URL/anon-key configuration source. Never place a service-role key in browser code.

## 1. Shared call contract

- All five read functions are in schema `public`, take no arguments, and return `jsonb`.
- All are `SECURITY DEFINER` with `search_path = ''`.
- All explicitly reject callers unless `private.is_platform_admin()` returns true, using SQLSTATE `42501`.
- `anon` EXECUTE: false.
- `authenticated` EXECUTE: true.
- The `commercial` schema has no USAGE for anon/authenticated/service_role in the inspected catalog. The UI must call the public RPC boundary, not query commercial tables directly.
- `private` schema USAGE: authenticated and service_role true, anon false. The UI must not call private helpers directly.
- All 22 reviewed commercial tables have RLS enabled, no policies, and no direct table grants to anon/authenticated/service_role in the inspected role grant view.

Expected client call pattern (illustrative only; adapt to the existing app's actual Supabase client initialization):
```ts
const { data, error } = await supabase.rpc("commercial_owner_dashboard");
if (error) {
  // map 42501 to a permission-denied state; do not silently show demo values
  throw error;
}
// validate data with a runtime schema before rendering
```

Never use `service_role` from a browser. Keep the five calls independent so a finance/support failure does not blank the owner home.

## 2. Exact response envelopes observed in function definitions

### `commercial_owner_dashboard()`
Top-level keys:
- `resellers: ResellerSummary[]`
- `products: ProductWithPlans[]`

Reseller summary fields:
`id, owner_user_id, legal_name, status, collection_mode, contract_starts_at, contract_ends_at, created_at, grants, tenant_count`.

Each grant:
`id, product_id, product_name, product_code, product_status, max_business_tenants, max_discount_percent, may_set_customer_price, valid_from, valid_until, revoked_at`.

Product fields:
`id, code, name, description, product_kind, version, lifecycle_status, plans`.

Each plan:
`id, code, name, price, currency, billing_period, is_active`.

### `commercial_owner_admin_directory()`
Top-level keys:
- `direct_companies: CompanyWithLicenses[]`
- `reseller_companies: ResellerCompanyWithLicenses[]`
- `resellers: ResellerDirectoryItem[]`
- `products: ProductDirectoryItem[]`

Company fields:
`tenant_id, display_name, status, contact_email, contact_phone, mapped_organization_id, created_at, licenses`.

Reseller-company items additionally include:
`reseller_id, reseller_name, reseller_status`.

License fields:
`license_id, product_id, product_code, product_name, product_status, plan_id, plan_name, license_status, starts_at, ends_at, grace_ends_at, purchased_price, currency, collection_mode_snapshot`.

Reseller directory fields:
`reseller_id, legal_name, status, collection_mode, contract_starts_at, contract_ends_at, company_count`.

Product directory fields:
`product_id, code, name, description, lifecycle_status, active_licenses, all_licenses`.

### `commercial_owner_access_targets()`
Top-level keys:
- `resellers: { id, name, status }[]`
- `tenants: { id, name, status, source_type }[]`
- `policies: { scope_type, scope_id, capability_key, is_allowed, updated_at }[]`

### `commercial_owner_financial_dashboard()`
Top-level keys:
- `invoices: InvoiceSummary[]`
- `collection_reports: CollectionReportSummary[]`
- `settlements: SettlementSummary[]`
- `ledger: LedgerEntrySummary[]`

Invoice fields:
`id, invoice_number, tenant_id, tenant_name, reseller_id, source_type, collection_mode_snapshot, amount, currency, commission_amount, maaref_due_amount, billing_period_start, billing_period_end, status, issued_at, due_at`.

Collection report fields:
`id, invoice_id, invoice_number, reseller_id, amount, currency, status, reported_at, review_note`.

Settlement fields:
`id, invoice_id, invoice_number, reseller_id, amount, currency, status, payment_reference, created_at, review_note`.

Ledger fields:
`id, invoice_id, reseller_id, tenant_id, event_type, amount, currency, occurred_at, reference_id`.

### `commercial_owner_support_dashboard()`
Top-level keys:
- `staff: SupportStaffSummary[]`
- `cases: SupportCaseSummary[]`
- `metrics: { open_cases, critical_cases, overdue_cases }`

Staff fields:
`user_id, support_level, is_active, scope_type, scope_id, capabilities, created_at`.

Case fields:
`case_id, target_type, company_name, subject, priority, status, assigned_to, sla_due_at, created_at`.

## 3. Data-volume and privacy caveats

The inspected functions aggregate entire matching tables into JSON arrays without pagination parameters or an explicit limit. This is a material scaling concern, especially for:
- all invoices, collection reports, settlements and ledger rows;
- all support cases;
- all tenants, licenses and resellers.

Do not call the financial/support aggregate repeatedly on every navigation or poll it on a timer. For the first read-only release:
1. load owner home and directory only on demand;
2. load finance and support only when the user opens those workspaces;
3. use short-lived in-memory caching, not localStorage, for live financial/support payloads;
4. avoid persisting PII/financial data in browser storage;
5. record response size and latency in isolated tests.

Before production-scale use, consider reviewed paginated/filterable read RPCs (date range, status, cursor/limit) rather than returning full ledgers and ticket histories in one JSON value. Any new RPC/migration requires separate review and must not be applied to production as part of this preview task.

## 4. UI-to-RPC routing proposal

| Preview workspace | First read RPC | Notes |
|---|---|---|
| Home | `commercial_owner_dashboard` | Only reseller/product summaries; does not supply operational order KPIs |
| Companies and resellers | `commercial_owner_admin_directory` | Use direct/reseller company arrays and licenses |
| Products and licenses | `commercial_owner_admin_directory` + `commercial_owner_dashboard` | Avoid duplicate call in same session; normalize by IDs |
| Access policies | `commercial_owner_access_targets` | Read only; policy changes remain disabled |
| Finance | `commercial_owner_financial_dashboard` | On-demand only; no writes |
| Support | `commercial_owner_support_dashboard` | On-demand only; no ticket mutations |

Important: these RPCs do not populate the entire 120-page prototype. Orders, couriers, dispatch, restaurant menus, bookings, sports, notifications, audit timelines and operational tracking need separate verified read contracts. Do not populate those screens with fabricated data from these owner RPCs.

## 5. Required isolated runtime test matrix

Use synthetic data only and an isolated/free local database after migration baseline blockers are resolved.

| Test identity | RPC | Expected |
|---|---|---|
| Anonymous | each of five read RPCs | denied; no data |
| Authenticated non-owner | each of five read RPCs | SQLSTATE 42501 / permission denied |
| Authenticated platform owner | each of five read RPCs | JSON object with exact envelope keys |
| Authenticated owner, commercial schema direct SELECT | reviewed commercial tables | denied |
| Authenticated non-owner, public RPC call | each of five read RPCs | denied consistently |
| Expired/invalid session | each of five read RPCs | auth failure; no cached sensitive payload displayed |

Additional checks:
- empty arrays render as empty states, not demo records;
- null/missing keys fail schema validation rather than silently rendering zeros;
- RPC timeout/network failure does not fall back to stale demo data without a clear “demo” label;
- finance/support calls are lazy-loaded and not repeatedly refetched;
- no service-role secret appears in built frontend assets;
- no response is persisted to localStorage/sessionStorage;
- the owner page does not expose sensitive payloads before the owner gate is resolved.

## 6. Current blockers and next implementation gate

1. The isolated local migration replay remains blocked by missing historical foundation sources and duplicate migration versions.
2. The preview is a standalone HTML file; no verified package/build entrypoint or Supabase browser client initialization was found at the repository root.
3. The live function definitions have not been exercised with owner/non-owner/anon identities.
4. The financial and support aggregate functions have no pagination/filter arguments.
5. `commercial_owner_issue_invoice(uuid,numeric,timestamptz)` has authenticated EXECUTE=false; do not connect this write action.

**Gate:** Do not add the five live RPC calls to the owner HTML until a safe, isolated runtime environment and actual authenticated test identities exist. The next step is to resolve the local replay baseline/build entrypoint without touching production, then implement the adapter and tests in that environment.
