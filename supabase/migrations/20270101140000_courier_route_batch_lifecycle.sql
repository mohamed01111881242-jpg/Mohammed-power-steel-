-- Persist a courier route plan for two already-accepted tasks without changing assignment or price state.
begin;

create table if not exists public.courier_route_batches (
 id uuid primary key default gen_random_uuid(),
 courier_source text not null check(courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 status text not null default 'active' check(status in ('active','needs_replan','completed','cancelled')),
 idempotency_key text not null,
 request_fingerprint text not null,
 distance_km numeric(10,2) not null check(distance_km>=0 and distance_km<=1000),
 duration_seconds integer not null check(duration_seconds>=0 and duration_seconds<=86400),
 route_geometry jsonb not null check(jsonb_typeof(route_geometry)='object'),
 stop_snapshot jsonb not null default '[]'::jsonb check(jsonb_typeof(stop_snapshot)='array'),
 cancellation_note text not null default '',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz,
 unique(courier_user_id,idempotency_key),
 check((courier_source='platform' and organization_id is null)
    or (courier_source='company' and organization_id is not null))
);

create table if not exists public.courier_route_batch_items (
 id uuid primary key default gen_random_uuid(),
 batch_id uuid not null references public.courier_route_batches(id) on delete cascade,
 courier_source text not null check(courier_source in ('company','platform')),
 assignment_id uuid not null,
 delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
 sequence_no smallint not null check(sequence_no between 1 and 4),
 stop_type text not null check(stop_type in ('pickup','dropoff')),
 latitude double precision not null check(latitude between -90 and 90),
 longitude double precision not null check(longitude between -180 and 180),
 label text not null,
 status text not null default 'active' check(status in ('active','completed','cancelled')),
 active_assignment_key text unique,
 created_at timestamptz not null default now(),
 unique(batch_id,sequence_no),
 unique(batch_id,delivery_request_id)
);

create index if not exists courier_route_batches_courier_idx
 on public.courier_route_batches(courier_user_id,status,created_at desc);
create index if not exists courier_route_batch_items_batch_idx
 on public.courier_route_batch_items(batch_id,sequence_no);

alter table public.courier_route_batches enable row level security;
alter table public.courier_route_batch_items enable row level security;
revoke all on public.courier_route_batches,public.courier_route_batch_items from public,anon,authenticated;

create or replace function public.create_courier_route_batch(
 p_source text,
 p_organization_id uuid,
 p_delivery_request_ids uuid[],
 p_stop_order jsonb,
 p_distance_km numeric,
 p_duration_seconds integer,
 p_route_geometry jsonb,
 p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_request_id uuid;
 v_assignment_id uuid;
 v_status text;
 v_stop jsonb;
 v_stop_type text;
 v_lat double precision;
 v_lng double precision;
 v_label text;
 v_sequence integer:=0;
 v_batch_id uuid;
 v_existing public.courier_route_batches%rowtype;
 v_fingerprint text;
 v_snapshot jsonb:='[]'::jsonb;
 v_item_count integer:=0;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
 if p_source not in ('company','platform') then raise exception 'نوع المندوب غير صالح' using errcode='22023'; end if;
 if p_source='company' then
  if p_organization_id is null or not private.is_org_member(p_organization_id)
   or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
   raise exception 'عضوية شركة توصيل مطلوبة' using errcode='42501';
  end if;
 else
  if p_organization_id is not null or not exists(
   select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved'
  ) then
   raise exception 'حساب مندوب معارف الحر غير معتمد' using errcode='42501';
  end if;
 end if;

 if p_delivery_request_ids is null or cardinality(p_delivery_request_ids)<>2
  or p_delivery_request_ids[1]=p_delivery_request_ids[2]
  or p_stop_order is null or jsonb_typeof(p_stop_order)<>'array'
  or jsonb_array_length(p_stop_order)<>2
  or p_distance_km is null or p_distance_km<0 or p_distance_km>1000
  or p_duration_seconds is null or p_duration_seconds<0 or p_duration_seconds>86400
  or p_route_geometry is null or jsonb_typeof(p_route_geometry)<>'object'
  or coalesce(length(trim(p_idempotency_key)),0) not between 8 and 128 then
  raise exception 'بيانات الجولة أو المهمتين غير مكتملة' using errcode='22023';
 end if;

 perform pg_advisory_xact_lock(hashtextextended(v_user::text,0));
 v_fingerprint:=md5(p_source||'|'||coalesce(p_organization_id::text,'')||'|'||
  (select string_agg(x::text,',' order by x::text) from unnest(p_delivery_request_ids) x)||'|'||
  p_stop_order::text||'|'||p_distance_km::text||'|'||p_duration_seconds::text||'|'||p_route_geometry::text);

 select * into v_existing from public.courier_route_batches b
 where b.courier_user_id=v_user and b.idempotency_key=p_idempotency_key
 for update;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then
   raise exception 'مفتاح الجولة مستخدم لطلب مختلف' using errcode='22023';
  end if;
  return jsonb_build_object('batch_id',v_existing.id,'status',v_existing.status,'idempotent_replay',true);
 end if;

 if p_source='company' then
  select count(*) into v_item_count
  from public.delivery_courier_assignments a
  where a.delivery_request_id=any(p_delivery_request_ids)
   and a.courier_user_id=v_user and a.provider_organization_id=p_organization_id
   and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
 else
  select count(*) into v_item_count
  from public.platform_delivery_assignments a
  where a.delivery_request_id=any(p_delivery_request_ids)
   and a.courier_user_id=v_user
   and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
 end if;
 if v_item_count<>2 then
  raise exception 'يجب أن تكون المهمتان نشطتين ومقبولتين ومسندتين إلى حسابك ومن نفس نوع المندوب' using errcode='42501';
 end if;

 insert into public.courier_route_batches(
  courier_source,organization_id,courier_user_id,idempotency_key,request_fingerprint,
  distance_km,duration_seconds,route_geometry
 ) values(
  p_source,p_organization_id,v_user,p_idempotency_key,v_fingerprint,
  p_distance_km,p_duration_seconds,p_route_geometry
 ) returning id into v_batch_id;

 for v_stop in select value from jsonb_array_elements(p_stop_order) loop
  v_request_id:=nullif(v_stop->>'delivery_request_id','')::uuid;
  v_stop_type:=v_stop->>'stop_type';
  if v_request_id is null or not (v_request_id=any(p_delivery_request_ids))
   or v_stop_type not in ('pickup','dropoff') then
   raise exception 'ترتيب نقاط الجولة غير صالح' using errcode='22023';
  end if;
  v_sequence:=v_sequence+1;
  if v_sequence>2 then raise exception 'عدد نقاط الجولة غير صالح' using errcode='22023'; end if;

  if p_source='company' then
   select a.id,a.status into v_assignment_id,v_status
   from public.delivery_courier_assignments a
   where a.delivery_request_id=v_request_id and a.courier_user_id=v_user
    and a.provider_organization_id=p_organization_id
   for update;
  else
   select a.id,a.status into v_assignment_id,v_status
   from public.platform_delivery_assignments a
   where a.delivery_request_id=v_request_id and a.courier_user_id=v_user
   for update;
  end if;
  if v_assignment_id is null then raise exception 'إحدى المهمتين لم تعد مسندة إليك' using errcode='42501'; end if;
  if v_stop_type='pickup' and v_status not in ('accepted','heading_to_pickup') then
   raise exception 'لا يمكن إدراج نقطة استلام بعد تأكيد الاستلام' using errcode='22023';
  elsif v_stop_type='dropoff' and v_status not in ('picked_up','heading_to_customer') then
   raise exception 'لا يمكن إدراج عنوان التسليم قبل تأكيد الاستلام' using errcode='42501';
  end if;

  v_lat:=null;v_lng:=null;
  if v_stop_type='pickup' then
   select d.pickup_latitude,d.pickup_longitude into v_lat,v_lng
   from public.delivery_route_details d where d.delivery_request_id=v_request_id;
   if v_lat is null or v_lng is null then
    select p.pickup_latitude,p.pickup_longitude into v_lat,v_lng
    from public.delivery_request_pickup_locations p where p.delivery_request_id=v_request_id;
   end if;
   v_label:='نقطة استلام';
  else
   select d.dropoff_latitude,d.dropoff_longitude into v_lat,v_lng
   from public.delivery_route_details d where d.delivery_request_id=v_request_id;
   if v_lat is null or v_lng is null then
    select h.dropoff_latitude,h.dropoff_longitude into v_lat,v_lng
    from public.service_requests r
    left join public.delivery_handoff_details h on h.request_id=coalesce(r.parent_request_id,r.id)
    where r.id=v_request_id;
   end if;
   v_label:='نقطة تسليم';
  end if;
  if v_lat is null or v_lng is null or v_lat not between -90 and 90 or v_lng not between -180 and 180 then
   raise exception 'إحداثيات إحدى نقاط الجولة غير متاحة أو غير صالحة' using errcode='22023';
  end if;

  insert into public.courier_route_batch_items(
   batch_id,courier_source,assignment_id,delivery_request_id,sequence_no,stop_type,
   latitude,longitude,label,active_assignment_key
  ) values(
   v_batch_id,p_source,v_assignment_id,v_request_id,v_sequence,v_stop_type,
   v_lat,v_lng,v_label,p_source||':'||v_assignment_id::text
  );

  v_snapshot:=v_snapshot||jsonb_build_array(jsonb_build_object(
   'sequence',v_sequence,'delivery_request_id',v_request_id,'stop_type',v_stop_type,
   'latitude',v_lat,'longitude',v_lng,'label',v_label
  ));
 end loop;

 if (select count(distinct delivery_request_id) from public.courier_route_batch_items where batch_id=v_batch_id)<>2 then
  raise exception 'يجب أن تحتوي الجولة على المهمتين دون تكرار' using errcode='22023';
 end if;
 update public.courier_route_batches set stop_snapshot=v_snapshot,updated_at=now() where id=v_batch_id;
 return jsonb_build_object('batch_id',v_batch_id,'status','active','stop_snapshot',v_snapshot,'idempotent_replay',false);
end;
$$;

create or replace function public.cancel_my_courier_route_batch(p_batch_id uuid,p_note text default '')
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare v_batch public.courier_route_batches%rowtype;
begin
 select * into v_batch from public.courier_route_batches
 where id=p_batch_id and courier_user_id=auth.uid()
 for update;
 if not found then raise exception 'الجولة غير موجودة أو لا تخص حسابك' using errcode='42501'; end if;
 if v_batch.status in ('completed','cancelled') then return true; end if;
 update public.courier_route_batch_items
 set status='cancelled',active_assignment_key=null
 where batch_id=p_batch_id and status='active';
 update public.courier_route_batches
 set status='cancelled',cancellation_note=left(trim(coalesce(p_note,'')),500),updated_at=now()
 where id=p_batch_id;
 return true;
end;
$$;

create or replace function private.sync_courier_route_batch_after_assignment()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
 v_source text:=case when tg_table_name='platform_delivery_assignments' then 'platform' else 'company' end;
 v_batch_id uuid;
begin
 if new.status is not distinct from old.status then return new; end if;
 if new.status in ('picked_up','heading_to_customer') then
  for v_batch_id in
   select distinct i.batch_id from public.courier_route_batch_items i
   join public.courier_route_batches b on b.id=i.batch_id
   where i.courier_source=v_source and i.assignment_id=new.id and b.status='active'
  loop
   update public.courier_route_batch_items set active_assignment_key=null
   where batch_id=v_batch_id and status='active';
   update public.courier_route_batches set status='needs_replan',updated_at=now()
   where id=v_batch_id and status='active';
  end loop;
 elsif new.status='delivered' then
  update public.courier_route_batch_items
  set status='completed',active_assignment_key=null
  where courier_source=v_source and assignment_id=new.id and status='active';
  update public.courier_route_batches b
  set status='completed',completed_at=now(),updated_at=now()
  where b.status in ('active','needs_replan') and exists(
   select 1 from public.courier_route_batch_items i where i.batch_id=b.id and i.assignment_id=new.id and i.courier_source=v_source
  ) and not exists(
   select 1 from public.courier_route_batch_items i where i.batch_id=b.id and i.status='active'
  );
 elsif new.status in ('failed','declined','cancelled') then
  for v_batch_id in
   select distinct i.batch_id from public.courier_route_batch_items i
   join public.courier_route_batches b on b.id=i.batch_id
   where i.courier_source=v_source and i.assignment_id=new.id and b.status in ('active','needs_replan')
  loop
   update public.courier_route_batch_items set status='cancelled',active_assignment_key=null
   where batch_id=v_batch_id and status='active';
   update public.courier_route_batches set status='cancelled',cancellation_note='تم إلغاء الجولة تلقائيًا بعد تعثر إحدى المهمات',updated_at=now()
   where id=v_batch_id and status='active';
  end loop;
 end if;
 return new;
end;
$$;

drop trigger if exists courier_route_batch_company_assignment_sync on public.delivery_courier_assignments;
create trigger courier_route_batch_company_assignment_sync
after update of status on public.delivery_courier_assignments
for each row execute function private.sync_courier_route_batch_after_assignment();

drop trigger if exists courier_route_batch_platform_assignment_sync on public.platform_delivery_assignments;
create trigger courier_route_batch_platform_assignment_sync
after update of status on public.platform_delivery_assignments
for each row execute function private.sync_courier_route_batch_after_assignment();

revoke all on function public.create_courier_route_batch(text,uuid,uuid[],jsonb,numeric,integer,jsonb,text) from public,anon;
grant execute on function public.create_courier_route_batch(text,uuid,uuid[],jsonb,numeric,integer,jsonb,text) to authenticated;
revoke all on function public.cancel_my_courier_route_batch(uuid,text) from public,anon;
grant execute on function public.cancel_my_courier_route_batch(uuid,text) to authenticated;

commit;
