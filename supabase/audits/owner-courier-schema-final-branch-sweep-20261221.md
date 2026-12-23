# Final branch-head sweep — owner-read RPC dependency recovery

Date: 2026-12-21  
Branch: `feature/maaref-commercial-platform`  
Scope: read-only GitHub tree inspection. No SQL was executed; no database or production project was contacted; no migrations were changed.

## Result

The repository branch listing returned 43 branch heads. The prior sweep had inspected 34. This final pass inspected the remaining nine branch heads:

- `feat/ambassador-account-linking-notifications` — `048af6db480d1cea81636d26317d6f0acbb05789`
- `feat/bus-city-route-stops` — `d791c209022b9bb894fe6e5a40ff8cbf1ffdf1a2`
- `feat/bus-city-routes-stops` — `91cd875855d3bbb23b7357fea3b0d4c1b3b4d33c`
- `feat/bus-stop-area-groups` — `371840f7999bbe47cd4bdd4959831616fbf2f148`
- `feat/complete-notification-event-coverage` — `d73729c39dcec5b21f2e696d5a2f05f84ab8e6fe`
- `feat/customer-ai-negotiation` — `04fce4aa14db4bb484334967244386ffb26ab653`
- `feat/maaref-ops-polish-1-8` — `050c93c7916a9ed0ce72b7c0d598af575139a518`
- `feat/repeating-urgent-alerts` — `976c42db279f627af58ffc1fd8e7f5c80be6a560`
- `feature/cloud-marketplace-workflows` — `2c946842fdc0eb48ac1d1759e2e0e56396efb3ed`

The first eight trees carry the previously known organization-scoped courier/delivery migration lineage and later platform hardening migrations. The `feature/cloud-marketplace-workflows` tree did not expose a courier/platform migration candidate. No new migration containing authoritative CREATE TABLE definitions for the ten unresolved `platform_*` courier/dispatch relations was identified.

## Consolidated branch/release conclusion

- Branch-head inventory: 43 total; 43 inspected across the two passes (34 + final 9).
- Release snapshots: all four distinct release commit trees inspected (six tags resolve to those four commits).
- The only recovered original courier DDL remains the organization-scoped set documented in `owner-read-rpc-dependency-closure-20261221.md`.
- No safe evidence supports renaming or substituting those organization-scoped tables for the ten platform-scoped relations.
- This is a complete branch-head and release-snapshot inventory, not an exhaustive traversal of every historical commit, deleted ref, fork, backup, or external artifact.

## Ten unresolved authoritative table sources

1. `platform_courier_profiles`
2. `platform_courier_presence`
3. `platform_courier_response_metrics`
4. `platform_courier_operating_hours`
5. `platform_courier_leave_requests`
6. `platform_courier_wallet_ledger`
7. `platform_courier_payout_requests`
8. `platform_delivery_assignments`
9. `platform_delivery_dispatch_attempts`
10. `platform_delivery_events`

## Safe next gate

The internal branch/tag recovery path is exhausted at the snapshot level. The next valid source is a verified database schema export, a migration backup, or another authoritative artifact supplied by the project owner. If none exists, the only safe route is a separately reviewed new schema-design proposal with explicit approval. Do not invent a historical migration, alter the existing migration order, enable replay, wire live mutations, or touch production to bypass this blocker.
