REVOKE EXECUTE ON FUNCTION public.list_restaurant_delivery_partners(uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.save_restaurant_delivery_partner(uuid,uuid,integer,boolean) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.remove_restaurant_delivery_partner(uuid,uuid) FROM PUBLIC, anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.list_platform_delivery_fees() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.review_delivery_company_fee(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.open_temp_courier_dispute(uuid,text) FROM PUBLIC, anon, authenticated;
