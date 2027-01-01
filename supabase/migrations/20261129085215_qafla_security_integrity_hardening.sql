
alter table qafla.conversations
  drop constraint conversations_tenant_id_channel_id_fkey;
alter table qafla.conversations
  add constraint conversations_tenant_id_channel_id_fkey
  foreign key (tenant_id,channel_id)
  references qafla.channels(tenant_id,id)
  on delete set null (channel_id);

alter table qafla.leads
  drop constraint leads_tenant_id_conversation_id_fkey;
alter table qafla.leads
  add constraint leads_tenant_id_conversation_id_fkey
  foreign key (tenant_id,conversation_id)
  references qafla.conversations(tenant_id,id)
  on delete set null (conversation_id);

alter table qafla.orders
  drop constraint orders_tenant_id_conversation_id_fkey;
alter table qafla.orders
  add constraint orders_tenant_id_conversation_id_fkey
  foreign key (tenant_id,conversation_id)
  references qafla.conversations(tenant_id,id)
  on delete set null (conversation_id);

alter table qafla.follow_up_tasks
  drop constraint follow_up_tasks_tenant_id_customer_id_fkey;
alter table qafla.follow_up_tasks
  add constraint follow_up_tasks_tenant_id_customer_id_fkey
  foreign key (tenant_id,customer_id)
  references qafla.customers(tenant_id,id)
  on delete set null (customer_id);

alter table qafla.follow_up_tasks
  drop constraint follow_up_tasks_tenant_id_conversation_id_fkey;
alter table qafla.follow_up_tasks
  add constraint follow_up_tasks_tenant_id_conversation_id_fkey
  foreign key (tenant_id,conversation_id)
  references qafla.conversations(tenant_id,id)
  on delete set null (conversation_id);

alter table qafla.order_items
  drop constraint order_items_tenant_id_product_id_fkey;
alter table qafla.order_items
  add constraint order_items_tenant_id_product_id_fkey
  foreign key (tenant_id,product_id)
  references qafla.products(tenant_id,id)
  on delete set null (product_id);

alter table qafla.tenants
  add constraint qafla_tenants_source_link_check
  check (
    (source = 'standalone' and maaref_organization_id is null)
    or
    (source = 'maaref' and maaref_organization_id is not null)
  );

alter table qafla.tenants
  drop constraint tenants_maaref_organization_id_fkey;
alter table qafla.tenants
  add constraint tenants_maaref_organization_id_fkey
  foreign key (maaref_organization_id)
  references public.organizations(id)
  on delete restrict;

drop policy qafla_tenant_insert on qafla.tenants;
create policy qafla_tenant_insert on qafla.tenants for insert to authenticated
with check (
  created_by = (select auth.uid())
  and (
    (source = 'standalone' and maaref_organization_id is null)
    or
    (source = 'maaref' and maaref_organization_id is not null and private.is_org_member(maaref_organization_id))
  )
);

drop policy qafla_tenant_update on qafla.tenants;
create policy qafla_tenant_update on qafla.tenants for update to authenticated
using (private.qafla_has_tenant_role(id,array['owner','admin']))
with check (
  private.qafla_has_tenant_role(id,array['owner','admin'])
  and (
    (source = 'standalone' and maaref_organization_id is null)
    or
    (source = 'maaref' and maaref_organization_id is not null and private.is_org_member(maaref_organization_id))
  )
);

drop policy qafla_product_costs_write on qafla.product_costs;
create policy qafla_product_costs_insert on qafla.product_costs for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));
create policy qafla_product_costs_update on qafla.product_costs for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));
create policy qafla_product_costs_delete on qafla.product_costs for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));
