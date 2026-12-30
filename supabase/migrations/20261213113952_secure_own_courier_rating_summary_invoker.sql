-- Allow couriers to read only customer ratings addressed to themselves.
-- The RPC returns a personal summary, so it can run as SECURITY INVOKER.
drop policy if exists courier_ratings_customer_self_read on public.courier_delivery_ratings;
create policy courier_ratings_customer_self_read
on public.courier_delivery_ratings
for select
to authenticated
using (
  ratee_user_id = (select auth.uid())
  and rater_role = 'customer'
);

revoke all on table public.courier_delivery_ratings from anon, authenticated;
grant select (id, ratee_user_id, rater_role, rating, comment, created_at)
on public.courier_delivery_ratings to authenticated;

alter function public.get_my_courier_rating_summary()
security invoker;
alter function public.get_my_courier_rating_summary()
set search_path = '';
