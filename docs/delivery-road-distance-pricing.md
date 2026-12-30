# Delivery road-distance pricing contract

- Distance is a trusted driving road route in meters; straight-line distance is rejected.
- Each restaurant or delivery organization owns its policy, and policy organization ID must match.
- Money is calculated in integer piastres.
- Each started kilometer beyond included distance is charged (ceil rounding).
- Quotes carry route provider/version, policy version, distance, fee breakdown and timestamp for immutable order snapshots.
- Maximum service distance and maximum fee are enforced.
- No route provider is wired in this isolated batch. A trusted server-side adapter must return profile=driving, distanceSource=road_route, provider and route version. The browser must not submit a trusted distance or final fee.
- No production migration, order RPC, checkout release flag, or live order behavior is changed.
