-- Defer restaurant delivery-leg creation until the restaurant explicitly marks
-- the accepted food order ready and calls create_restaurant_food_order_delivery_request.
-- The legacy AFTER INSERT trigger created an incomplete child immediately at checkout.
-- Keep the existing RPC: it locks the parent food order and atomically writes the
-- delivery request, pickup location, copied customer handoff, route, and partner dispatch.
DROP TRIGGER IF EXISTS create_delivery_request_after_food_order ON public.service_requests;
