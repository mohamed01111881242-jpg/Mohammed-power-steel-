# Commercial white-label storefront identity

The standalone customer storefront is separate from the core Maaref customer app. It does not change `app.html`, customer routes, or core Maaref branding.

## Domain-to-tenant resolution
- `commercial_public_branding_by_hostname(text)` resolves only an exact, verified, primary hostname.
- The tenant must be `active`; draft, trial, suspended, closed, pending, unverified, and non-primary domains return no identity.
- Public response is deliberately limited to trade name, HTTPS logo URL, two validated colors, and HTTPS website URL.
- No tenant ID, contact person, phone, email, address, membership, reseller, subscription, billing, or operational data is exposed.
- The function uses a fixed empty search path and exposes no direct table grants.

## Customer storefront
- `commercial-storefront.html` is a separate customer-facing white-label shell.
- `commercial-storefront-branding.js` reads the browser hostname and requests the narrow public RPC.
- It does not accept a tenant ID or query-string override, preventing arbitrary tenant branding selection.
- Unknown/unverified domains show a neutral status and keep the neutral fallback identity.
- The service catalog, ordering, customer login, and support workflows remain placeholders until their own tenant-scoped APIs are implemented and tested.

## Validation boundary
The migration is included in the free ephemeral PostgreSQL workflow. The workflow tests verified-primary resolution, rejection of pending/unverified and unknown domains, active-tenant gating, and absence of private fields. This is not a live Supabase/PostgREST/DNS/production deployment test. No production migration or deployment is performed by this change.
