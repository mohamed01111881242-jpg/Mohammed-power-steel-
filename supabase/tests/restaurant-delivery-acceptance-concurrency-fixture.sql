-- Disposable-only fixture for simultaneous acceptance of one restaurant delivery.
-- Requires the decline-concurrency fixture to have created the two companies/users.
\set ON_ERROR_STOP on

INSERT INTO public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public
) VALUES (
 '94000000-0000-4000-8000-000000000001',
 '92000000-0000-4000-8000-000000000001',
 '91000000-0000-4000-8000-000000000001',
 'delivery','طلب توصيل خارجي: اختبار قبول متزامن',
 'Disposable simultaneous acceptance race test','القاهرة','open',false
) ON CONFLICT(id) DO NOTHING;

-- Use company-scoped rules, matching the production per-company quote model.
INSERT INTO public.delivery_pricing_rules(
 id,organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,is_active
) VALUES
 ('95000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000002','in_city',10,2,10,true),
 ('95000000-0000-4000-8000-000000000002','92000000-0000-4000-8000-000000000003','in_city',12,2,12,true)
ON CONFLICT (organization_id,trip_type) WHERE organization_id IS NOT NULL AND is_active
DO NOTHING;

-- Both companies are made eligible in this isolated race fixture so the test
-- exercises the serialized accept path itself, not only the three-minute queue gate.
INSERT INTO public.restaurant_external_delivery_dispatch(
 delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status,
 turn_started_at,response_deadline_at
) VALUES
 ('94000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000002',1,'pending',now(),now()+interval '3 minutes'),
 ('94000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000003',2,'pending',now(),now()+interval '3 minutes')
ON CONFLICT(delivery_request_id,delivery_organization_id) DO UPDATE
SET status='pending',turn_started_at=now(),response_deadline_at=now()+interval '3 minutes',
    responded_by=NULL,responded_at=NULL,response_notes=NULL,offer_id=NULL;

INSERT INTO public.delivery_route_quotes(
 delivery_request_id,organization_id,pricing_rule_id,road_distance_km,delivery_fee_egp,quote_expires_at
) VALUES
 ('94000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000002',
  (SELECT id FROM public.delivery_pricing_rules WHERE organization_id='92000000-0000-4000-8000-000000000002' AND trip_type='in_city' AND is_active LIMIT 1),
  5,20,now()+interval '15 minutes'),
 ('94000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000003',
  (SELECT id FROM public.delivery_pricing_rules WHERE organization_id='92000000-0000-4000-8000-000000000003' AND trip_type='in_city' AND is_active LIMIT 1),
  6,22,now()+interval '15 minutes')
ON CONFLICT(delivery_request_id,organization_id) WHERE organization_id IS NOT NULL
DO UPDATE SET pricing_rule_id=excluded.pricing_rule_id,road_distance_km=excluded.road_distance_km,
 delivery_fee_egp=excluded.delivery_fee_egp,quote_created_at=now(),
 quote_expires_at=excluded.quote_expires_at,updated_at=now();
