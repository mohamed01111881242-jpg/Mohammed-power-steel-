-- Remove the obsolete 9-argument RPC overload. The active restaurant workflow
-- must use the 10-argument overload that includes measured GPS accuracy.
drop function if exists public.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,timestamptz,text,text
);
drop function if exists private.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,timestamptz,text,text
);
