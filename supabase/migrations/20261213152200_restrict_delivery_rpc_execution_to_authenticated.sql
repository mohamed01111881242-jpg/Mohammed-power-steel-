revoke all on function public.submit_delivery_handoff_proof(
 uuid,text,text,text,double precision,double precision,double precision,text,text,text
) from public,anon,authenticated;
grant execute on function public.submit_delivery_handoff_proof(
 uuid,text,text,text,double precision,double precision,double precision,text,text,text
) to authenticated;

revoke all on function private.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) from public,anon;
grant execute on function private.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) to authenticated;
