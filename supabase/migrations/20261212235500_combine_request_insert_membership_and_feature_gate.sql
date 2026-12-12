alter policy request_insert_member on public.service_requests
with check (
  created_by = (select auth.uid())
  and private.is_org_member(organization_id)
  and public.platform_feature_is_enabled(
    case
      when request_type = any(array['food_order'::text,'delivery'::text]) then 'delivery_orders'::text
      else 'marketplace_requests'::text
    end
  )
);
drop policy if exists service_requests_feature_gate on public.service_requests;
