
create schema if not exists qafla;
grant usage on schema qafla to authenticated;

create table qafla.tenants (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 120),
  source text not null default 'standalone' check (source in ('standalone','maaref')),
  maaref_organization_id uuid unique references public.organizations(id) on delete set null,
  created_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'active' check (status in ('active','suspended','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id)
);

create table qafla.tenant_members (
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  member_role text not null default 'sales' check (member_role in ('owner','admin','manager','sales','analyst')),
  status text not null default 'active' check (status in ('active','invited','suspended')),
  created_at timestamptz not null default now(),
  primary key (tenant_id,user_id)
);

create or replace function private.qafla_is_tenant_member(p_tenant_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from qafla.tenant_members tm
    where tm.tenant_id = p_tenant_id
      and tm.user_id = (select auth.uid())
      and tm.status = 'active'
  );
$$;

create or replace function private.qafla_has_tenant_role(p_tenant_id uuid, p_roles text[])
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from qafla.tenant_members tm
    where tm.tenant_id = p_tenant_id
      and tm.user_id = (select auth.uid())
      and tm.status = 'active'
      and tm.member_role = any(p_roles)
  );
$$;

revoke all on function private.qafla_is_tenant_member(uuid) from public;
revoke all on function private.qafla_has_tenant_role(uuid,text[]) from public;
grant execute on function private.qafla_is_tenant_member(uuid) to authenticated;
grant execute on function private.qafla_has_tenant_role(uuid,text[]) to authenticated;

create or replace function private.qafla_add_owner_membership()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into qafla.tenant_members(tenant_id,user_id,member_role,status)
  values (new.id,new.created_by,'owner','active')
  on conflict (tenant_id,user_id) do nothing;
  return new;
end;
$$;
revoke all on function private.qafla_add_owner_membership() from public;
create trigger qafla_tenant_owner_membership
after insert on qafla.tenants
for each row execute function private.qafla_add_owner_membership();

create table qafla.customers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  display_name text not null,
  phone text,
  email text,
  source text not null default 'manual' check (source in ('manual','whatsapp','instagram','messenger','maaref','website','other')),
  notes text,
  tags text[] not null default '{}',
  assigned_to uuid references auth.users(id) on delete set null,
  last_contact_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id,id)
);
create index qafla_customers_tenant_created_idx on qafla.customers(tenant_id,created_at desc);
create index qafla_customers_tenant_phone_idx on qafla.customers(tenant_id,phone);

create table qafla.products (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  name text not null,
  sku text,
  description text,
  price numeric(12,2) not null default 0 check (price >= 0),
  currency text not null default 'EGP',
  stock_quantity numeric(12,2),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id,id),
  unique (tenant_id,sku)
);
create index qafla_products_tenant_active_idx on qafla.products(tenant_id,is_active);

create table qafla.product_costs (
  tenant_id uuid not null,
  product_id uuid not null,
  unit_cost numeric(12,2) not null default 0 check (unit_cost >= 0),
  updated_at timestamptz not null default now(),
  primary key (tenant_id,product_id),
  foreign key (tenant_id,product_id) references qafla.products(tenant_id,id) on delete cascade
);

create table qafla.channels (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  provider text not null check (provider in ('whatsapp','instagram','messenger')),
  external_account_id text,
  display_name text,
  connection_status text not null default 'not_connected' check (connection_status in ('not_connected','pending','connected','expired','error')),
  credential_ref text,
  metadata jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id,id),
  unique (tenant_id,provider,external_account_id)
);

create table qafla.conversations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  customer_id uuid not null,
  channel_id uuid,
  external_thread_id text,
  status text not null default 'open' check (status in ('open','pending','won','lost','archived')),
  assigned_to uuid references auth.users(id) on delete set null,
  last_message_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id,id),
  foreign key (tenant_id,customer_id) references qafla.customers(tenant_id,id) on delete cascade,
  foreign key (tenant_id,channel_id) references qafla.channels(tenant_id,id) on delete set null
);
create index qafla_conversations_tenant_status_idx on qafla.conversations(tenant_id,status,last_message_at desc);

create table qafla.messages (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  conversation_id uuid not null,
  direction text not null check (direction in ('inbound','outbound','internal')),
  content_type text not null default 'text' check (content_type in ('text','image','audio','video','document','location','template','other')),
  body text,
  provider_message_id text,
  delivery_status text not null default 'received' check (delivery_status in ('received','queued','sent','delivered','read','failed')),
  metadata jsonb not null default '{}',
  created_at timestamptz not null default now(),
  foreign key (tenant_id,conversation_id) references qafla.conversations(tenant_id,id) on delete cascade
);
create index qafla_messages_conversation_created_idx on qafla.messages(tenant_id,conversation_id,created_at);
create unique index qafla_messages_provider_id_idx on qafla.messages(tenant_id,provider_message_id) where provider_message_id is not null;

create table qafla.leads (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  customer_id uuid not null,
  conversation_id uuid,
  stage text not null default 'new' check (stage in ('new','contacted','qualified','proposal','won','lost')),
  temperature text not null default 'warm' check (temperature in ('cold','warm','hot')),
  expected_value numeric(12,2) check (expected_value is null or expected_value >= 0),
  assigned_to uuid references auth.users(id) on delete set null,
  lost_reason text,
  next_action_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (tenant_id,customer_id) references qafla.customers(tenant_id,id) on delete cascade,
  foreign key (tenant_id,conversation_id) references qafla.conversations(tenant_id,id) on delete set null
);
create index qafla_leads_pipeline_idx on qafla.leads(tenant_id,stage,temperature);

create table qafla.orders (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  customer_id uuid not null,
  conversation_id uuid,
  maaref_request_id uuid,
  order_number text not null,
  status text not null default 'draft' check (status in ('draft','pending','confirmed','in_progress','ready','delivered','cancelled')),
  subtotal numeric(12,2) not null default 0 check (subtotal >= 0),
  discount numeric(12,2) not null default 0 check (discount >= 0),
  total numeric(12,2) not null default 0 check (total >= 0),
  currency text not null default 'EGP',
  delivery_address text,
  due_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id,id),
  unique (tenant_id,order_number),
  foreign key (tenant_id,customer_id) references qafla.customers(tenant_id,id) on delete restrict,
  foreign key (tenant_id,conversation_id) references qafla.conversations(tenant_id,id) on delete set null
);
create index qafla_orders_tenant_status_idx on qafla.orders(tenant_id,status,created_at desc);

create table qafla.order_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  order_id uuid not null,
  product_id uuid,
  item_name text not null,
  quantity numeric(12,2) not null default 1 check (quantity > 0),
  unit_price numeric(12,2) not null default 0 check (unit_price >= 0),
  line_total numeric(12,2) not null default 0 check (line_total >= 0),
  foreign key (tenant_id,order_id) references qafla.orders(tenant_id,id) on delete cascade,
  foreign key (tenant_id,product_id) references qafla.products(tenant_id,id) on delete set null
);

create table qafla.follow_up_tasks (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  customer_id uuid,
  conversation_id uuid,
  assigned_to uuid references auth.users(id) on delete set null,
  title text not null,
  due_at timestamptz,
  status text not null default 'open' check (status in ('open','done','cancelled')),
  task_type text not null default 'follow_up' check (task_type in ('follow_up','call','meeting','quote','delivery','other')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (tenant_id,customer_id) references qafla.customers(tenant_id,id) on delete set null,
  foreign key (tenant_id,conversation_id) references qafla.conversations(tenant_id,id) on delete set null
);
create index qafla_followups_due_idx on qafla.follow_up_tasks(tenant_id,status,due_at);

create table qafla.tenant_settings (
  tenant_id uuid primary key references qafla.tenants(id) on delete cascade,
  reply_mode text not null default 'approve' check (reply_mode in ('approve','automatic','mixed')),
  allow_discounts boolean not null default false,
  max_discount_percent numeric(5,2) not null default 0 check (max_discount_percent between 0 and 100),
  business_rules jsonb not null default '{}',
  knowledge_base jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table qafla.tenants enable row level security;
alter table qafla.tenant_members enable row level security;
alter table qafla.customers enable row level security;
alter table qafla.products enable row level security;
alter table qafla.product_costs enable row level security;
alter table qafla.channels enable row level security;
alter table qafla.conversations enable row level security;
alter table qafla.messages enable row level security;
alter table qafla.leads enable row level security;
alter table qafla.orders enable row level security;
alter table qafla.order_items enable row level security;
alter table qafla.follow_up_tasks enable row level security;
alter table qafla.tenant_settings enable row level security;

create policy qafla_tenant_select on qafla.tenants for select to authenticated
using (private.qafla_is_tenant_member(id));
create policy qafla_tenant_insert on qafla.tenants for insert to authenticated
with check (created_by = (select auth.uid()));
create policy qafla_tenant_update on qafla.tenants for update to authenticated
using (private.qafla_has_tenant_role(id,array['owner','admin']))
with check (private.qafla_has_tenant_role(id,array['owner','admin']));

create policy qafla_members_select on qafla.tenant_members for select to authenticated
using (user_id = (select auth.uid()) or private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_customers_select on qafla.customers for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_customers_insert on qafla.customers for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_customers_update on qafla.customers for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_customers_delete on qafla.customers for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_products_select on qafla.products for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_products_insert on qafla.products for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_products_update on qafla.products for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));
create policy qafla_products_delete on qafla.products for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));

create policy qafla_product_costs_select on qafla.product_costs for select to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));
create policy qafla_product_costs_write on qafla.product_costs for all to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin']));

create policy qafla_channels_select on qafla.channels for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_channels_write on qafla.channels for all to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_conversations_select on qafla.conversations for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_conversations_insert on qafla.conversations for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_conversations_update on qafla.conversations for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_conversations_delete on qafla.conversations for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_messages_select on qafla.messages for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_messages_insert on qafla.messages for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_messages_update on qafla.messages for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_leads_select on qafla.leads for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_leads_insert on qafla.leads for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_leads_update on qafla.leads for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_leads_delete on qafla.leads for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_orders_select on qafla.orders for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_orders_insert on qafla.orders for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_orders_update on qafla.orders for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_orders_delete on qafla.orders for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_order_items_select on qafla.order_items for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_order_items_insert on qafla.order_items for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_order_items_update on qafla.order_items for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_order_items_delete on qafla.order_items for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_followups_select on qafla.follow_up_tasks for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_followups_insert on qafla.follow_up_tasks for insert to authenticated
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_followups_update on qafla.follow_up_tasks for update to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager','sales']));
create policy qafla_followups_delete on qafla.follow_up_tasks for delete to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

create policy qafla_settings_select on qafla.tenant_settings for select to authenticated
using (private.qafla_is_tenant_member(tenant_id));
create policy qafla_settings_write on qafla.tenant_settings for all to authenticated
using (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']))
with check (private.qafla_has_tenant_role(tenant_id,array['owner','admin','manager']));

grant select, insert, update, delete on all tables in schema qafla to authenticated;
alter default privileges in schema qafla grant select, insert, update, delete on tables to authenticated;
