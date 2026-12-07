#!/usr/bin/env python3
"""Static contract checks for the customer request -> provider offer -> decision flow."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
customer = (root / "customer.html").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")
decision = (root / "supabase/migrations/20261130123000_lock_offer_updates_behind_decision_rpc.sql").read_text(encoding="utf-8")
food_link = (root / "supabase/migrations/20261201195309_link_food_orders_to_delivery_requests.sql").read_text(encoding="utf-8")
handoff = (root / "supabase/migrations/20261201195329_secure_delivery_handoff_details.sql").read_text(encoding="utf-8")

checks = {
    "Customer request creation is authenticated": "if(!user)" in customer and "created_by:user.id" in customer,
    "Customer requests start open and public": "status:'open',is_public:true" in customer,
    "Food and parcel requests save private handoff details": "['food_order','delivery'].includes(kind)" in customer and "db.rpc('save_delivery_handoff'" in customer,
    "Parcel route details are only created for parcel delivery": "if(kind==='delivery')" in customer and "save_customer_parcel_route" in customer,
    "Customer accepts or rejects through the decision RPC": "db.rpc('respond_to_offer'" in customer,
    "Provider loads requests through the membership-checked matching RPC": "db.rpc('match_service_requests_for_provider'" in provider,
    "Provider offer insert records creator, organization and submitted state": "db.from('offers').insert({request_id:requestId,provider_organization_id:orgId,created_by:user.id" in provider and "status:'submitted'" in provider,
    "Decision RPC requires authentication and request-owner manager role": "auth.uid()" in decision and "private.has_org_role(v_request_org_id" in decision,
    "Decision RPC locks request row before decision": "for update" in decision,
    "Decision RPC only processes submitted offers": "status = 'submitted'" in decision,
    "Accepting an offer moves request to in_progress": "set status = 'in_progress'" in decision,
    "Accepting one offer rejects other submitted offers": "id <> p_offer_id" in decision and "set status = 'rejected'" in decision,
    "Food order creates a unique linked delivery child": "parent_request_id" in food_link and "create_delivery_request_for_food_order" in food_link and "on conflict (parent_request_id)" in food_link,
    "Handoff details are private and RLS protected": "enable row level security" in handoff and "revoke all on public.delivery_handoff_details from public, anon, authenticated" in handoff,
    "Only customer or accepted delivery company can read handoff": "o.status = 'accepted'" in handoff and "provider_org.account_type = 'delivery_company'" in handoff and "private.is_org_member" in handoff,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
if failed:
    raise SystemExit(f"{len(failed)} marketplace flow contract(s) failed")
print(f"Marketplace request/offer flow contracts OK: {len(checks)} checks.")
