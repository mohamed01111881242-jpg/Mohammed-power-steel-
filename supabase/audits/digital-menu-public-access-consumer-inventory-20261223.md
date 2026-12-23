# Public Menu Access — Consumer Inventory and Test Gate

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`

## Source inspection

Inspected the current development-branch source for:
- `restaurant.html`
- `admin.html`
- `storefront.js`
- `restaurant-checkout.html`
- `digital-menu-manager.html`

### Direct `restaurant_menu_items` consumers

1. `restaurant.html`
   - Reads menu rows filtered by the selected `organization_id`.
   - Inserts and updates menu rows.
   - Toggles availability and deletes rows.
   - UI submit handler checks current membership role is owner/admin/manager.
   - The page obtains an authenticated Supabase session and hides the app when signed out.
   - Database RLS remains the authoritative control; frontend role checks are not a security boundary.

2. `admin.html`
   - The platform owner workspace reads restaurant menu items for a selected restaurant.
   - It inserts menu items, and toggles availability.
   - The cloud session is authenticated; the page additionally checks the configured owner email and calls `get_platform_subscription_dashboard` before exposing owner workspace.
   - Database RLS remains authoritative. The owner UI checks do not themselves grant organization membership or bypass table policy.

### Commercial public flow

3. `storefront.js`
   - Loads public commercial storefront through `commercial_public_tenant_storefront`.
   - Does not directly select `restaurant_menu_items`.

4. `restaurant-checkout.html`
   - Re-fetches current published menu data through `commercial_public_tenant_storefront`.
   - Does not directly select `restaurant_menu_items`.

5. `digital-menu-manager.html`
   - Uses tenant management RPCs; no direct menu-item table access found in the inspected file.

## Implications for policy remediation

- Do not revoke `anon` table SELECT globally until public standalone restaurant pages have been migrated to an explicit public read API and compatibility-tested.
- Do not weaken or replace the authenticated manager ALL policy. It is currently membership-scoped to owner/admin/manager.
- The owner workspace's direct table operations still require the applicable RLS permissions. Being a platform owner in the UI is not proof of restaurant membership.
- The commercial public storefront RPC path can remain the intended public interface for tenant-managed storefronts.
- The direct anon table policy should be split by ownership mode: standalone public restaurants retain public access; tenant-managed restaurants must pass the commercial publication/license/active-relationship rules. A revoked/inactive commercial relationship must not fall through into the standalone path.

## Test matrix additions based on actual consumers

### Restaurant manager
- Signed out: page does not expose menu editor.
- Signed in as owner/admin/manager of selected restaurant: list, insert, update, availability toggle and delete work.
- Signed in as member/read-only or unrelated user: writes fail at RLS even if a client manipulates the UI.
- Switching organization does not permit cross-organization row reads or writes.

### Platform owner workspace
- Authenticated configured owner with valid platform dashboard access: workspace loads.
- Wrong email, signed-out user, or missing platform access: workspace stays gated.
- Owner is not a member of a restaurant: direct item insert/update remains denied unless an explicit, separately audited platform-admin policy exists. Do not add a bypass as part of public-read remediation.

### Public visitors
- Standalone listed restaurants remain readable by anon.
- Tenant-managed restaurants are readable only while commercial tenant publication, license/entitlement, and active branch/link conditions are valid.
- Unpublished, expired, paused, inactive-link, inactive-branch, unavailable-item, and unlisted-restaurant cases are denied/omitted.
- The storefront RPC and direct REST table path agree on commercial eligibility.

## Evidence boundary

This is source and policy-structure inspection only. No anonymous HTTP exploit test, browser integration test, row-level fixture test, production policy change, or migration execution was performed. The current RLS policy remains unchanged. This document is not a release approval.
