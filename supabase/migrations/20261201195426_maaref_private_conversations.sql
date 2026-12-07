-- Private, role-scoped conversations for the seven approved Maaref communication channels.
create table if not exists public.maaref_conversations(
 id uuid primary key default gen_random_uuid(),
 conversation_type text not null check(conversation_type in
  ('company_courier','courier_restaurant','customer_courier','company_restaurant',
   'restaurant_customer','restaurant_platform','delivery_company_platform')),
 service_request_id uuid references public.service_requests(id) on delete set null,
 organization_id uuid references public.organizations(id) on delete restrict,
 customer_user_id uuid references auth.users(id) on delete restrict,
 courier_user_id uuid references auth.users(id) on delete restrict,
 created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 last_message_at timestamptz not null default now()
);
create unique index if not exists maaref_conversations_relationship_uidx
 on public.maaref_conversations(
  conversation_type,
  coalesce(service_request_id,'00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(organization_id,'00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(customer_user_id,'00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(courier_user_id,'00000000-0000-0000-0000-000000000000'::uuid)
 );
create index if not exists maaref_conversations_recent_idx on public.maaref_conversations(last_message_at desc);
create table if not exists public.maaref_conversation_participants(
 conversation_id uuid not null references public.maaref_conversations(id) on delete cascade,
 user_id uuid references auth.users(id) on delete cascade,
 organization_id uuid references public.organizations(id) on delete cascade,
 participant_role text not null check(participant_role in ('company','courier','restaurant','customer','platform')),
 last_read_at timestamptz,
 joined_at timestamptz not null default now(),
 check(user_id is not null or participant_role='platform'),
 unique(conversation_id,user_id,participant_role)
);
create index if not exists maaref_chat_participant_user_idx on public.maaref_conversation_participants(user_id,conversation_id);
create table if not exists public.maaref_chat_messages(
 id uuid primary key default gen_random_uuid(),
 conversation_id uuid not null references public.maaref_conversations(id) on delete cascade,
 sender_user_id uuid not null references auth.users(id) on delete restrict,
 body text not null check(length(trim(body)) between 1 and 5000),
 attachment_url text,
 attachment_name text,
 created_at timestamptz not null default now(),
 edited_at timestamptz
);
create index if not exists maaref_chat_messages_recent_idx on public.maaref_chat_messages(conversation_id,created_at desc);
alter table public.maaref_conversations enable row level security;
alter table public.maaref_conversation_participants enable row level security;
alter table public.maaref_chat_messages enable row level security;
revoke all on public.maaref_conversations,public.maaref_conversation_participants,public.maaref_chat_messages from public,anon,authenticated;

create or replace function private.can_access_maaref_conversation(p_conversation_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.maaref_conversation_participants p
  where p.conversation_id=p_conversation_id and p.user_id=(select auth.uid()))
 or (private.is_platform_admin() and exists(
  select 1 from public.maaref_conversations c where c.id=p_conversation_id
   and c.conversation_type in ('restaurant_platform','delivery_company_platform')));
$$;

create or replace function public.create_maaref_conversation(
 p_type text,p_service_request_id uuid default null,
 p_target_organization_id uuid default null,p_target_user_id uuid default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_user uuid:=auth.uid(); v_customer uuid; v_courier uuid;
 v_org uuid; v_restaurant uuid; v_company uuid; v_kind text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_type not in ('company_courier','courier_restaurant','customer_courier','company_restaurant',
  'restaurant_customer','restaurant_platform','delivery_company_platform') then
  raise exception 'Invalid conversation type';
 end if;

 if p_type='company_courier' then
  v_company:=p_target_organization_id;v_courier:=coalesce(p_target_user_id,v_user);
  if v_company is null or (not private.is_org_member(v_company) and v_courier<>v_user)
   or not exists(select 1 from public.organizations where id=v_company and account_type='delivery_company')
   or not exists(select 1 from public.memberships where organization_id=v_company and user_id=v_courier)
   or not exists(select 1 from public.delivery_courier_presence where organization_id=v_company and user_id=v_courier) then
   raise exception 'Company and courier relationship not authorized' using errcode='42501'; end if;
  v_org:=v_company;
 elsif p_type='courier_restaurant' then
  v_courier:=coalesce(p_target_user_id,v_user);
  select r.created_by,o.provider_organization_id,a.provider_organization_id into v_customer,v_restaurant,v_company
   from public.service_requests r
   join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
   join public.delivery_courier_assignments a on a.delivery_request_id=d.id
   join public.offers o on o.request_id=r.id and o.status='accepted'
   join public.organizations ro on ro.id=o.provider_organization_id and ro.account_type='restaurant'
   where r.id=p_service_request_id and a.courier_user_id=v_courier
   order by a.offered_at desc limit 1;
  if v_restaurant is null or (v_user<>v_courier and not private.is_org_member(v_restaurant))
   or (p_target_organization_id is not null and p_target_organization_id<>v_restaurant) then
   raise exception 'Courier or restaurant is not linked to this order' using errcode='42501'; end if;
  v_org:=v_restaurant;
 elsif p_type='customer_courier' then
  if exists(select 1 from public.service_requests r where r.id=p_service_request_id and r.created_by=v_user) then
   v_customer:=v_user;
   select r.created_by,a.courier_user_id,a.provider_organization_id into v_customer,v_courier,v_company
   from public.service_requests r
   join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
   join public.delivery_courier_assignments a on a.delivery_request_id=d.id
   where r.id=p_service_request_id and r.created_by=v_customer
    and (p_target_user_id is null or a.courier_user_id=p_target_user_id)
   order by a.offered_at desc limit 1;
  else
   v_customer:=p_target_user_id;
   select r.created_by,a.courier_user_id,a.provider_organization_id into v_customer,v_courier,v_company
   from public.service_requests r
   join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
   join public.delivery_courier_assignments a on a.delivery_request_id=d.id
   where r.id=p_service_request_id and r.created_by=v_customer and a.courier_user_id=v_user
   order by a.offered_at desc limit 1;
  end if;
  if v_courier is null then
   raise exception 'Customer and courier are not linked to this order' using errcode='42501'; end if;
 elsif p_type='company_restaurant' then
  v_company:=p_target_organization_id;
  select o.provider_organization_id,r.created_by,a.courier_user_id into v_restaurant,v_customer,v_courier
   from public.service_requests r
   join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
   join public.delivery_courier_assignments a on a.delivery_request_id=d.id
   join public.offers o on o.request_id=r.id and o.status='accepted'
   join public.organizations ro on ro.id=o.provider_organization_id and ro.account_type='restaurant'
   where r.id=p_service_request_id and a.provider_organization_id=v_company
   order by a.offered_at desc limit 1;
  if v_company is null or v_restaurant is null
   or not exists(select 1 from public.organizations where id=v_company and account_type='delivery_company')
   or not exists(select 1 from public.organizations where id=v_restaurant and account_type='restaurant')
   or (not private.is_org_member(v_company) and not private.is_org_member(v_restaurant)) then
   raise exception 'Company and restaurant are not linked by this delivery' using errcode='42501'; end if;
  v_org:=v_company;
 elsif p_type='restaurant_customer' then
  select o.provider_organization_id,r.created_by,a.courier_user_id,a.provider_organization_id
   into v_restaurant,v_customer,v_courier,v_company
   from public.service_requests r join public.offers o on o.request_id=r.id and o.status='accepted'
   join public.organizations ro on ro.id=o.provider_organization_id and ro.account_type='restaurant'
   left join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
   left join public.delivery_courier_assignments a on a.delivery_request_id=d.id
   where r.id=p_service_request_id and (r.created_by=v_user or o.provider_organization_id in
    (select organization_id from public.memberships where user_id=v_user));
  if v_restaurant is null or not exists(select 1 from public.organizations where id=v_restaurant and account_type='restaurant') then
   raise exception 'Restaurant can chat only about its own customer order' using errcode='42501'; end if;
  v_org:=v_restaurant;
 elsif p_type='restaurant_platform' then
  v_org:=p_target_organization_id;
  if v_org is null or (not private.is_org_member(v_org) and not private.is_platform_admin())
   or not exists(select 1 from public.organizations where id=v_org and account_type='restaurant') then
   raise exception 'Restaurant membership required' using errcode='42501'; end if;
 elsif p_type='delivery_company_platform' then
  v_org:=p_target_organization_id;
  if v_org is null or (not private.is_org_member(v_org) and not private.is_platform_admin())
   or not exists(select 1 from public.organizations where id=v_org and account_type='delivery_company') then
   raise exception 'Delivery company membership required' using errcode='42501'; end if;
 end if;

 -- Reuse the active thread for the same relationship/order.
 select c.id into v_id from public.maaref_conversations c
 where c.conversation_type=p_type
  and c.service_request_id is not distinct from p_service_request_id
  and c.organization_id is not distinct from v_org
  and c.customer_user_id is not distinct from v_customer
  and c.courier_user_id is not distinct from v_courier
 order by c.created_at desc limit 1;
 if v_id is not null then return v_id; end if;

 insert into public.maaref_conversations(conversation_type,service_request_id,organization_id,
  customer_user_id,courier_user_id,created_by)
 values(p_type,p_service_request_id,v_org,v_customer,v_courier,v_user)
 on conflict do nothing returning id into v_id;
 if v_id is null then
  select c.id into v_id from public.maaref_conversations c
  where c.conversation_type=p_type
   and c.service_request_id is not distinct from p_service_request_id
   and c.organization_id is not distinct from v_org
   and c.customer_user_id is not distinct from v_customer
   and c.courier_user_id is not distinct from v_courier
  order by c.created_at desc limit 1;
  return v_id;
 end if;

 if p_type='company_courier' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_company,'company' from public.memberships m where m.organization_id=v_company
  on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  values(v_id,v_courier,v_company,'courier') on conflict do nothing;
 elsif p_type='courier_restaurant' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  values(v_id,v_courier,v_company,'courier') on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_restaurant,'restaurant' from public.memberships m where m.organization_id=v_restaurant
  on conflict do nothing;
 elsif p_type='customer_courier' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,participant_role)
  values(v_id,v_customer,'customer'),(v_id,v_courier,'courier') on conflict do nothing;
 elsif p_type='company_restaurant' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_company,'company' from public.memberships m where m.organization_id=v_company
  on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_restaurant,'restaurant' from public.memberships m where m.organization_id=v_restaurant
  on conflict do nothing;
 elsif p_type='restaurant_customer' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_restaurant,'restaurant' from public.memberships m where m.organization_id=v_restaurant
  on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,user_id,participant_role)
  values(v_id,v_customer,'customer') on conflict do nothing;
 elsif p_type='restaurant_platform' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_org,'restaurant' from public.memberships m where m.organization_id=v_org
  on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,participant_role)
  values(v_id,'platform') on conflict do nothing;
 elsif p_type='delivery_company_platform' then
  insert into public.maaref_conversation_participants(conversation_id,user_id,organization_id,participant_role)
  select v_id,m.user_id,v_org,'company' from public.memberships m where m.organization_id=v_org
  on conflict do nothing;
  insert into public.maaref_conversation_participants(conversation_id,participant_role)
  values(v_id,'platform') on conflict do nothing;
 end if;
 return v_id;
end;
$$;

create or replace function public.list_my_maaref_conversations()
returns table(conversation_id uuid,conversation_type text,service_request_id uuid,
 organization_id uuid,customer_user_id uuid,courier_user_id uuid,last_message_at timestamptz,
 unread_count bigint,other_party text)
language plpgsql stable security definer set search_path=''
as $$
begin
 return query
 select c.id,c.conversation_type,c.service_request_id,c.organization_id,c.customer_user_id,
  c.courier_user_id,c.last_message_at,
  (select count(*) from public.maaref_chat_messages m
   where m.conversation_id=c.id and m.sender_user_id<>(select auth.uid())
    and m.created_at>coalesce(p.last_read_at,'epoch'::timestamptz)),
  coalesce(o.name,case when c.conversation_type in ('restaurant_platform','delivery_company_platform') then 'دعم منصة معارف' else 'محادثة خدمة' end)
 from public.maaref_conversations c
 join public.maaref_conversation_participants p on p.conversation_id=c.id
 left join public.organizations o on o.id=c.organization_id
 where p.user_id=(select auth.uid()) or
  (private.is_platform_admin() and c.conversation_type in ('restaurant_platform','delivery_company_platform'))
 order by c.last_message_at desc limit 200;
end;
$$;

create or replace function public.list_maaref_chat_messages(p_conversation_id uuid,p_before timestamptz default null)
returns table(id uuid,sender_user_id uuid,body text,attachment_url text,attachment_name text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.can_access_maaref_conversation(p_conversation_id) then
  raise exception 'Conversation access denied' using errcode='42501'; end if;
 return query select m.id,m.sender_user_id,m.body,m.attachment_url,m.attachment_name,m.created_at
 from public.maaref_chat_messages m where m.conversation_id=p_conversation_id
  and (p_before is null or m.created_at<p_before)
 order by m.created_at desc limit 100;
end;
$$;

create or replace function public.send_maaref_chat_message(
 p_conversation_id uuid,p_body text,p_attachment_url text default null,p_attachment_name text default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_body text:=trim(coalesce(p_body,''));
begin
 if not private.can_access_maaref_conversation(p_conversation_id) then
  raise exception 'Conversation access denied' using errcode='42501'; end if;
 if length(v_body)>5000 or v_body='' then
  raise exception 'Message must contain text or an attachment'; end if;
 insert into public.maaref_chat_messages(conversation_id,sender_user_id,body,attachment_url,attachment_name)
 values(p_conversation_id,(select auth.uid()),coalesce(v_body,''),p_attachment_url,p_attachment_name)
 returning id into v_id;
 update public.maaref_conversations set last_message_at=now() where id=p_conversation_id;
 return v_id;
end;
$$;

create or replace function public.mark_maaref_chat_read(p_conversation_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not private.can_access_maaref_conversation(p_conversation_id) then
  raise exception 'Conversation access denied' using errcode='42501'; end if;
 update public.maaref_conversation_participants set last_read_at=now()
 where conversation_id=p_conversation_id and user_id=(select auth.uid());
end;
$$;

revoke all on function public.create_maaref_conversation(text,uuid,uuid,uuid) from public,anon;
revoke all on function public.list_my_maaref_conversations() from public,anon;
revoke all on function public.list_maaref_chat_messages(uuid,timestamptz) from public,anon;
revoke all on function public.send_maaref_chat_message(uuid,text,text,text) from public,anon;
revoke all on function public.mark_maaref_chat_read(uuid) from public,anon;
grant execute on function public.create_maaref_conversation(text,uuid,uuid,uuid) to authenticated;
grant execute on function public.list_my_maaref_conversations() to authenticated;
grant execute on function public.list_maaref_chat_messages(uuid,timestamptz) to authenticated;
grant execute on function public.send_maaref_chat_message(uuid,text,text,text) to authenticated;
grant execute on function public.mark_maaref_chat_read(uuid) to authenticated;

create or replace function public.list_my_maaref_chat_targets()
returns table(conversation_type text,service_request_id uuid,organization_id uuid,target_user_id uuid,label text)
language plpgsql stable security definer set search_path=''
as $$
begin
 return query
 -- A company manager/member can open a private team chat with its courier.
 select 'company_courier'::text,null::uuid,m.organization_id,m.user_id,
  coalesce(u.email,'مندوب')::text
 from public.memberships mine
 join public.organizations co on co.id=mine.organization_id and co.account_type='delivery_company'
 join public.memberships m on m.organization_id=mine.organization_id and m.user_id<>(select auth.uid())
 join public.delivery_courier_presence presence on presence.organization_id=m.organization_id and presence.user_id=m.user_id
 left join auth.users u on u.id=m.user_id
 where mine.user_id=(select auth.uid())
 union all
 -- Courier can start the same company/courier thread from their own account.
 select 'company_courier'::text,null::uuid,mine.organization_id,null::uuid,
  coalesce(co.name,'شركة التوصيل')::text
 from public.memberships mine
 join public.organizations co on co.id=mine.organization_id and co.account_type='delivery_company'
 join public.delivery_courier_presence own_presence on own_presence.organization_id=mine.organization_id and own_presence.user_id=mine.user_id
 where mine.user_id=(select auth.uid())
 union all
 -- Courier to the restaurant handling a delivery assigned to this courier.
 select 'courier_restaurant'::text,r.id,rest.id,null::uuid,
  coalesce(rest.name,'المطعم')::text
 from public.delivery_courier_assignments a
 join public.service_requests d on d.id=a.delivery_request_id
 join public.service_requests r on r.id=d.parent_request_id
 join public.offers accepted on accepted.request_id=r.id and accepted.status='accepted'
 join public.organizations rest on rest.id=accepted.provider_organization_id and rest.account_type='restaurant'
 where a.courier_user_id=(select auth.uid())
 union all
 -- Restaurant may start a chat with the courier assigned to its accepted order.
 select 'courier_restaurant'::text,r.id,rest.id,a.courier_user_id,
  coalesce(courier.email,'المندوب المكلف')::text
 from public.memberships mine
 join public.offers accepted on accepted.provider_organization_id=mine.organization_id and accepted.status='accepted'
 join public.service_requests r on r.id=accepted.request_id
 join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
 join public.delivery_courier_assignments a on a.delivery_request_id=d.id
 join public.organizations rest on rest.id=mine.organization_id and rest.account_type='restaurant'
 left join auth.users courier on courier.id=a.courier_user_id
 where mine.user_id=(select auth.uid())
 union all
 -- Customer to the currently assigned courier.
 select 'customer_courier'::text,r.id,a.provider_organization_id,a.courier_user_id,
  coalesce(u.email,'المندوب المكلف')::text
 from public.service_requests r
 join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
 join public.delivery_courier_assignments a on a.delivery_request_id=d.id
 left join auth.users u on u.id=a.courier_user_id
 where r.created_by=(select auth.uid())
 union all
 -- Courier may start a chat with the customer who owns the assigned order.
 select 'customer_courier'::text,r.id,a.provider_organization_id,r.created_by,
  coalesce(u.email,'العميل')::text
 from public.delivery_courier_assignments a
 join public.service_requests d on d.id=a.delivery_request_id
 join public.service_requests r on r.id=d.parent_request_id
 left join auth.users u on u.id=r.created_by
 where a.courier_user_id=(select auth.uid())
 union all
 -- Delivery company to restaurant for its assigned delivery.
 select 'company_restaurant'::text,r.id,a.provider_organization_id,null::uuid,
  coalesce(rest.name,'المطعم')::text
 from public.memberships mine
 join public.delivery_courier_assignments a on a.provider_organization_id=mine.organization_id
 join public.service_requests d on d.id=a.delivery_request_id
 join public.service_requests r on r.id=d.parent_request_id
 join public.offers accepted on accepted.request_id=r.id and accepted.status='accepted'
 join public.organizations rest on rest.id=accepted.provider_organization_id and rest.account_type='restaurant'
 where mine.user_id=(select auth.uid())
 union all
 -- Restaurant may start the company/restaurant thread for the linked delivery.
 select 'company_restaurant'::text,r.id,a.provider_organization_id,null::uuid,
  coalesce(co.name,'شركة التوصيل')::text
 from public.memberships mine
 join public.offers accepted on accepted.provider_organization_id=mine.organization_id and accepted.status='accepted'
 join public.service_requests r on r.id=accepted.request_id
 join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
 join public.delivery_courier_assignments a on a.delivery_request_id=d.id
 join public.organizations rest on rest.id=mine.organization_id and rest.account_type='restaurant'
 join public.organizations co on co.id=a.provider_organization_id and co.account_type='delivery_company'
 where mine.user_id=(select auth.uid())
 union all
 -- Restaurant to the customer who placed the restaurant order.
 select 'restaurant_customer'::text,r.id,mine.organization_id,r.created_by,
  coalesce(u.email,'العميل')::text
 from public.memberships mine
 join public.offers accepted on accepted.provider_organization_id=mine.organization_id and accepted.status='accepted'
 join public.service_requests r on r.id=accepted.request_id
 join public.organizations o on o.id=mine.organization_id and o.account_type='restaurant'
 left join auth.users u on u.id=r.created_by
 where mine.user_id=(select auth.uid())
 union all
 -- Customer may also start the restaurant/customer thread for their own accepted restaurant order.
 select 'restaurant_customer'::text,r.id,accepted.provider_organization_id,r.created_by,
  coalesce(rest.name,'المطعم')::text
 from public.service_requests r
 join public.offers accepted on accepted.request_id=r.id and accepted.status='accepted'
 join public.organizations rest on rest.id=accepted.provider_organization_id and rest.account_type='restaurant'
 where r.created_by=(select auth.uid())
 union all
 select 'restaurant_platform'::text,null::uuid,mine.organization_id,null::uuid,'دعم منصة معارف'::text
 from public.memberships mine join public.organizations o on o.id=mine.organization_id
 where mine.user_id=(select auth.uid()) and o.account_type='restaurant'
 union all
 select 'delivery_company_platform'::text,null::uuid,mine.organization_id,null::uuid,'دعم منصة معارف'::text
 from public.memberships mine join public.organizations o on o.id=mine.organization_id
 where mine.user_id=(select auth.uid()) and o.account_type='delivery_company'
 union all
 select 'restaurant_platform'::text,null::uuid,o.id,null::uuid,'دعم مطعم: '||o.name
 from public.organizations o where private.is_platform_admin() and o.account_type='restaurant'
 union all
 select 'delivery_company_platform'::text,null::uuid,o.id,null::uuid,'دعم شركة توصيل: '||o.name
 from public.organizations o where private.is_platform_admin() and o.account_type='delivery_company';
end;
$$;
revoke all on function public.list_my_maaref_chat_targets() from public,anon;
grant execute on function public.list_my_maaref_chat_targets() to authenticated;

-- Avoid duplicate rows for platform administrators and show the actual counterpart.
create or replace function public.list_my_maaref_conversations()
returns table(conversation_id uuid,conversation_type text,service_request_id uuid,
 organization_id uuid,customer_user_id uuid,courier_user_id uuid,last_message_at timestamptz,
 unread_count bigint,other_party text)
language sql stable security definer set search_path=''
as $$
 select c.id,c.conversation_type,c.service_request_id,c.organization_id,c.customer_user_id,
  c.courier_user_id,c.last_message_at,
  (select count(*) from public.maaref_chat_messages m
   where m.conversation_id=c.id and m.sender_user_id<>(select auth.uid())
    and m.created_at>coalesce((select p.last_read_at from public.maaref_conversation_participants p
      where p.conversation_id=c.id and p.user_id=(select auth.uid()) limit 1),'epoch'::timestamptz)),
  case
   when c.conversation_type='company_courier' then
    case when exists(select 1 from public.maaref_conversation_participants p
       where p.conversation_id=c.id and p.user_id=(select auth.uid()) and p.participant_role='courier')
     then coalesce(o.name,'شركة التوصيل')
     else coalesce((select u.email from auth.users u where u.id=c.courier_user_id),'المندوب') end
   when c.conversation_type='customer_courier' then
    case when c.customer_user_id=(select auth.uid())
     then coalesce((select u.email from auth.users u where u.id=c.courier_user_id),'المندوب')
     else coalesce((select u.email from auth.users u where u.id=c.customer_user_id),'العميل') end
   when c.conversation_type='courier_restaurant' then
    case when c.courier_user_id=(select auth.uid())
     then coalesce(o.name,'المطعم')
     else coalesce((select u.email from auth.users u where u.id=c.courier_user_id),'المندوب') end
   when c.conversation_type='restaurant_customer' then
    case when c.customer_user_id=(select auth.uid())
     then coalesce(o.name,'المطعم')
     else coalesce((select u.email from auth.users u where u.id=c.customer_user_id),'العميل') end
   when c.conversation_type='company_restaurant' then
    case when exists(select 1 from public.maaref_conversation_participants p
       where p.conversation_id=c.id and p.user_id=(select auth.uid()) and p.participant_role='company')
     then coalesce((select org.name from public.maaref_conversation_participants p
       join public.organizations org on org.id=p.organization_id
       where p.conversation_id=c.id and p.participant_role='restaurant' limit 1),'المطعم')
     else coalesce(o.name,'شركة التوصيل') end
   when c.conversation_type in ('restaurant_platform','delivery_company_platform')
    then case when private.is_platform_admin() then coalesce(o.name,'نشاط على معارف') else 'دعم منصة معارف' end
   else coalesce(o.name,'طرف المحادثة')
  end
 from public.maaref_conversations c
 left join public.organizations o on o.id=c.organization_id
 where exists(select 1 from public.maaref_conversation_participants p
   where p.conversation_id=c.id and p.user_id=(select auth.uid()))
  or (private.is_platform_admin() and c.conversation_type in ('restaurant_platform','delivery_company_platform'))
 order by c.last_message_at desc limit 200;
$$;

create or replace function public.mark_maaref_chat_read(p_conversation_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not private.can_access_maaref_conversation(p_conversation_id) then
  raise exception 'Conversation access denied' using errcode='42501'; end if;
 if private.is_platform_admin() then
  insert into public.maaref_conversation_participants(conversation_id,user_id,participant_role)
  select p_conversation_id,(select auth.uid()),'platform'
  where exists(select 1 from public.maaref_conversations c where c.id=p_conversation_id
   and c.conversation_type in ('restaurant_platform','delivery_company_platform'))
  on conflict do nothing;
 end if;
 update public.maaref_conversation_participants set last_read_at=now()
 where conversation_id=p_conversation_id and user_id=(select auth.uid());
end;
$$;
