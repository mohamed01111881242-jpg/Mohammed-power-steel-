# Restaurant checkout commercial entitlement gate (2026-12-25)

## Implementation in the proposal branch

The disposable checkout proposal now calls `private.restaurant_tenant_checkout_is_entitled(restaurant_organization_id)` before pricing and persistence. The helper is SECURITY DEFINER with an empty search_path and has EXECUTE revoked from PUBLIC, anon, and authenticated; it is called from the checkout SECURITY DEFINER function.

The helper fails closed unless all of these conditions hold:
- The restaurant organization is linked to an active commercial tenant as a restaurant unit.
- The tenant is active and its mapped organization matches the restaurant brand organization.
- The requested restaurant organization is an active branch of that tenant and brand.
- A tenant license exists for `digital_menu` or `maaref_core`, and the product lifecycle is `pilot` or `available`.
- The license is active/trialing and within its date window, or grace with an explicit unexpired `grace_ends_at`.
- The license contains a numeric `restaurants.max` entitlement greater than zero.
- For direct tenants, both tenant and license have no reseller attribution.
- For reseller tenants, tenant and license reseller IDs match, the reseller contract is active/in date, and a matching unrevoked product grant is in date.

## Tests added

- A listed restaurant with no commercial entitlement is rejected.
- A direct tenant with a valid license and positive entitlement can complete checkout.
- A reseller tenant with a matching active reseller, product grant, license, branch, and positive entitlement can complete checkout.
- Existing pricing, idempotency, rollback, role denial, direct API RLS, and concurrent same-key tests remain in the same workflow.

## Live production facts — read-only

The inspected tenant `الشرقاوي للكبدة` currently has an active tenant, active restaurant organization link, active branch, and active tenant owner membership, but no tenant license rows and no license entitlement rows. The `digital_menu` and `maaref_core` products are both still `in_development`. Therefore the new helper will fail closed for this live tenant until an approved license/entitlement and product lifecycle are configured.

No production SQL was applied. No lifecycle status or owner access policy was changed. The proposal and fixture are on the development reconciliation branch only.

## Important limits

The accepted entitlement representation in this proposal is a JSON numeric scalar for `restaurants.max`. Existing production data contained no license entitlement rows to establish another representation. If the commercial catalog intends an object shape such as `{limit: 10}`, that contract must be confirmed and tested before migration.

CI run 42 exposed a truncated first helper draft; CI run 43 then exposed a duplicate appended function body. Both were corrected. CI run 44 passed proposal application and the full atomic order/pricing/authorization/rollback regression, including direct and reseller entitlement cases, but its RLS check had a stale expected public-menu count after the reseller fixture added a second available item. CI run 46 passed every step, including static checks, proposal application, direct/reseller authorization, rollback, anon denial, RLS boundaries, and concurrent same-key checkout. CI run 47 passed every step with the refined negative case: the restaurant had an active tenant, active organization link, and active branch but no license, and checkout correctly rejected it. CI run 48 also passed the expanded matrix: expired licenses are rejected, products still in development are rejected, and a reseller with a valid explicit grace window is accepted. The complete static, proposal-apply, atomic regression, anon denial, direct RLS, and concurrency workflow passed. Do not treat that final fixture refinement as verified until run 47 completes.

## Release remains blocked

Do not apply this proposal to production until run 43 passes, exact live policy/ACL review is complete, the entitlement value contract is approved, and the owner explicitly approves the product lifecycle/license setup. Checkout remains fail-closed in the customer UI.