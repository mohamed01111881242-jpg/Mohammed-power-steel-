
drop policy qafla_channels_write on qafla.channels;
create policy qafla_channels_insert on qafla.channels for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_channels_update on qafla.channels for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_channels_delete on qafla.channels for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));

drop policy qafla_settings_write on qafla.tenant_settings;
create policy qafla_settings_insert on qafla.tenant_settings for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_settings_update on qafla.tenant_settings for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_settings_delete on qafla.tenant_settings for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));

create index qafla_conversations_assigned_idx on qafla.conversations(assigned_to);
create index qafla_conversations_channel_idx on qafla.conversations(tenant_id,channel_id);
create index qafla_conversations_customer_idx on qafla.conversations(tenant_id,customer_id);
create index qafla_customers_assigned_idx on qafla.customers(assigned_to);
create index qafla_followups_assigned_idx on qafla.follow_up_tasks(assigned_to);
create index qafla_followups_conversation_idx on qafla.follow_up_tasks(tenant_id,conversation_id);
create index qafla_followups_customer_idx on qafla.follow_up_tasks(tenant_id,customer_id);
create index qafla_leads_assigned_idx on qafla.leads(assigned_to);
create index qafla_leads_conversation_idx on qafla.leads(tenant_id,conversation_id);
create index qafla_leads_customer_idx on qafla.leads(tenant_id,customer_id);
create index qafla_order_items_order_idx on qafla.order_items(tenant_id,order_id);
create index qafla_order_items_product_idx on qafla.order_items(tenant_id,product_id);
create index qafla_orders_conversation_idx on qafla.orders(tenant_id,conversation_id);
create index qafla_orders_customer_idx on qafla.orders(tenant_id,customer_id);
create index qafla_tenant_members_user_idx on qafla.tenant_members(user_id);
create index qafla_tenants_created_by_idx on qafla.tenants(created_by);
