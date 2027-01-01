-- Atomic order creation: inserts the order and its line items in one transaction.
-- Function runs as the caller; existing RLS policies remain in force.
create or replace function qafla.create_order_with_items(
  p_tenant_id uuid,
  p_customer_id uuid,
  p_order_number text,
  p_notes text,
  p_items jsonb
)
returns table(order_id uuid, order_number text, subtotal numeric, total numeric)
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_order_id uuid;
  v_subtotal numeric(14,2);
begin
  if p_tenant_id is null or p_customer_id is null then
    raise exception 'العميل والنشاط مطلوبان';
  end if;
  if p_order_number is null or length(trim(p_order_number)) = 0 then
    raise exception 'رقم الطلب مطلوب';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'أضف منتجاً واحداً على الأقل';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_items) as item
    where nullif(trim(item->>'item_name'), '') is null
       or coalesce((item->>'quantity')::numeric, 0) <= 0
       or coalesce((item->>'unit_price')::numeric, -1) < 0
  ) then
    raise exception 'راجع أسماء المنتجات والكميات والأسعار';
  end if;

  select coalesce(sum((item->>'quantity')::numeric * (item->>'unit_price')::numeric), 0)
  into v_subtotal
  from jsonb_array_elements(p_items) as item;

  insert into qafla.orders (
    tenant_id, customer_id, order_number, status, subtotal, discount, total, currency, notes
  ) values (
    p_tenant_id, p_customer_id, trim(p_order_number), 'pending', v_subtotal, 0, v_subtotal, 'EGP', nullif(trim(p_notes), '')
  ) returning id into v_order_id;

  insert into qafla.order_items (
    tenant_id, order_id, product_id, item_name, quantity, unit_price, line_total
  )
  select
    p_tenant_id, v_order_id, nullif(item->>'product_id', '')::uuid,
    trim(item->>'item_name'), (item->>'quantity')::numeric,
    (item->>'unit_price')::numeric,
    (item->>'quantity')::numeric * (item->>'unit_price')::numeric
  from jsonb_array_elements(p_items) as item;

  return query select v_order_id, trim(p_order_number), v_subtotal, v_subtotal;
end;
$function$;

revoke all on function qafla.create_order_with_items(uuid, uuid, text, text, jsonb) from public;
revoke all on function qafla.create_order_with_items(uuid, uuid, text, text, jsonb) from anon;
grant execute on function qafla.create_order_with_items(uuid, uuid, text, text, jsonb) to authenticated;
