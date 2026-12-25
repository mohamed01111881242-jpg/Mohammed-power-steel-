-- Restore the authenticated restaurant-manager RPC contract that is present in the
-- original restaurant_delivery_partners migration but absent from the live ACL snapshot.
-- The routines retain their SECURITY DEFINER role checks and empty search_path.
begin;
revoke all on function public.list_restaurant_delivery_partners(uuid) from public, anon;
revoke all on function public.save_restaurant_delivery_partner(uuid, uuid, integer, boolean) from public, anon;
revoke all on function public.remove_restaurant_delivery_partner(uuid, uuid) from public, anon;
grant execute on function public.list_restaurant_delivery_partners(uuid) to authenticated;
grant execute on function public.save_restaurant_delivery_partner(uuid, uuid, integer, boolean) to authenticated;
grant execute on function public.remove_restaurant_delivery_partner(uuid, uuid) to authenticated;
commit;
