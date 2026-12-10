-- DRAFT ONLY: Public work exchange for Maaref.
-- Not in supabase/migrations. Do not apply to production without schema/RLS review.
-- No phone/email is copied to provider-facing results. Contact sharing is a later,
-- explicit consent step that should open an authenticated private conversation.

create table if not exists public.organization_worker_preferences (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  is_accepting boolean not null default false,
  professions text[] not null default '{}',
  service_areas text[] not null default '{}',
  employment_types text[] not null default '{}',
  updated_at timestamptz not null default now(),
  constraint organization_worker_preferences_employment_types_check
    check (employment_types <@ array['full_time','daily','project','training']::text[])
);

create table if not exists public.maaref_worker_requests (
  id uuid primary key default gen_random_uuid(),
  worker_user_id uuid not null references auth.users(id) on delete cascade,
  profession text not null,
  city text not null,
  service_areas text[] not null default '{}',
  employment_type text not null
    check (employment_type in ('full_time','daily','project','training')),
  experience_years numeric
    check (experience_years is null or experience_years between 0 and 60),
  skills text[] not null default '{}',
  availability text,
  note text,
  status text not null default 'open'
    check (status in ('open','paused','closed')),
  expires_at timestamptz not null default (now() + interval '30 days'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maaref_worker_requests_profession_check
    check (length(trim(profession)) between 2 and 120),
  constraint maaref_worker_requests_city_check
    check (length(trim(city)) between 2 and 120),
  constraint maaref_worker_requests_note_check
    check (note is null or length(note) <= 1200)
);

create table if not exists public.maaref_worker_request_responses (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.maaref_worker_requests(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  responded_by uuid not null references auth.users(id),
  status text not null default 'interested'
    check (status in ('interested','invited','declined','withdrawn')),
  organization_note text,
  worker_contact_approved boolean not null default false,
  worker_contact_declined boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(request_id, organization_id),
  constraint maaref_worker_response_note_check
    check (organization_note is null or length(organization_note) <= 800)
);

create index if not exists maaref_worker_requests_open_city_idx
  on public.maaref_worker_requests(city, expires_at desc)
  where status = 'open';
create index if not exists maaref_worker_requests_worker_idx
  on public.maaref_worker_requests(worker_user_id, created_at desc);
create index if not exists maaref_worker_requests_areas_gin
  on public.maaref_worker_requests using gin(service_areas);
create index if not exists org_worker_preferences_professions_gin
  on public.organization_worker_preferences using gin(professions);
create index if not exists org_worker_preferences_areas_gin
  on public.organization_worker_preferences using gin(service_areas);
create index if not exists maaref_worker_responses_org_idx
  on public.maaref_worker_request_responses(organization_id, status, created_at desc);
-- Prevent concurrent duplicate active requests for the same worker and job target.
create unique index if not exists maaref_worker_requests_active_unique
  on public.maaref_worker_requests(
    worker_user_id, (lower(profession)), (lower(city)), employment_type
  )
  where status in ('open','paused');

alter table public.organization_worker_preferences enable row level security;
alter table public.maaref_worker_requests enable row level security;
-- Extend the existing Maaref private chat for worker-to-organization contact,
-- without exposing phone/email and only after explicit worker approval.
alter table public.maaref_conversations
  drop constraint if exists maaref_conversations_conversation_type_check;
alter table public.maaref_conversations
  add constraint maaref_conversations_conversation_type_check
  check (conversation_type = any(array[
    'company_courier','courier_restaurant','customer_courier','company_restaurant',
    'restaurant_customer','restaurant_platform','delivery_company_platform',
    'worker_organization'
  ]::text[]));

alter table public.maaref_conversation_participants
  drop constraint if exists maaref_conversation_participants_participant_role_check;
alter table public.maaref_conversation_participants
  add constraint maaref_conversation_participants_participant_role_check
  check (participant_role = any(array[
    'company','courier','restaurant','customer','platform','worker','provider'
  ]::text[]));

create unique index if not exists maaref_worker_exchange_conversation_unique
  on public.maaref_conversations(organization_id,customer_user_id)
  where conversation_type='worker_organization';

alter table public.maaref_worker_request_responses enable row level security;

-- Direct table access is intentionally closed. The authenticated RPCs below
-- perform ownership and organization-role checks on the server.
revoke all on public.organization_worker_preferences from anon, authenticated;
revoke all on public.maaref_worker_requests from anon, authenticated;
revoke all on public.maaref_worker_request_responses from anon, authenticated;

create or replace function public.upsert_organization_worker_preferences(
  p_organization_id uuid,
  p_is_accepting boolean,
  p_professions text[],
  p_service_areas text[],
  p_employment_types text[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null
    or not private.has_org_role(p_organization_id, array['owner','admin','manager']) then
    raise exception 'Organization manager access required' using errcode = '42501';
  end if;
  if not exists(
    select 1 from public.organizations o
    where o.id=p_organization_id and o.is_listed=true
      and o.account_type not in ('customer','delivery_company')
  ) then
    raise exception 'Only listed service organizations can join the work exchange';
  end if;
  if coalesce(array_length(p_professions,1),0) > 30
    or coalesce(array_length(p_service_areas,1),0) > 30
    or coalesce(array_length(p_employment_types,1),0) > 4 then
    raise exception 'Too many preference values';
  end if;
  if exists (
    select 1 from unnest(coalesce(p_employment_types,'{}')) as u(value)
    where u.value not in ('full_time','daily','project','training')
  ) then
    raise exception 'Invalid employment type';
  end if;
  insert into public.organization_worker_preferences(
    organization_id,is_accepting,professions,service_areas,employment_types,updated_at
  ) values (
    p_organization_id,coalesce(p_is_accepting,false),
    coalesce(p_professions,'{}'),coalesce(p_service_areas,'{}'),
    coalesce(p_employment_types,'{}'),now()
  )
  on conflict(organization_id) do update set
    is_accepting=excluded.is_accepting,
    professions=excluded.professions,
    service_areas=excluded.service_areas,
    employment_types=excluded.employment_types,
    updated_at=now();
end;
$$;

create or replace function public.create_maaref_worker_request(
  p_profession text,
  p_city text,
  p_service_areas text[],
  p_employment_type text,
  p_experience_years numeric default null,
  p_skills text[] default '{}',
  p_availability text default null,
  p_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if nullif(trim(p_profession),'') is null or nullif(trim(p_city),'') is null then
    raise exception 'Profession and city are required';
  end if;
  if p_employment_type not in ('full_time','daily','project','training') then
    raise exception 'Invalid employment type';
  end if;
  if p_experience_years is not null and p_experience_years not between 0 and 60 then
    raise exception 'Invalid experience';
  end if;
  if coalesce(array_length(p_service_areas,1),0)>30
    or coalesce(array_length(p_skills,1),0)>30 then
    raise exception 'Too many areas or skills';
  end if;
  if translate(concat_ws(' ',p_profession,p_city,
      array_to_string(coalesce(p_service_areas,'{}'),' '),
      array_to_string(coalesce(p_skills,'{}'),' '),p_availability,p_note),
      '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789')
      ~* '([[:alnum:]._%+-]+@[[:alnum:].-]+[.][A-Za-z]{2,}|([+]?[0-9][0-9[:space:]().-]{6,}[0-9]))' then
    raise exception 'Do not include phone numbers or email addresses in public work request details';
  end if;

  -- The partial unique index makes this safe under simultaneous submissions.
  insert into public.maaref_worker_requests(
    worker_user_id,profession,city,service_areas,employment_type,
    experience_years,skills,availability,note
  ) values (
    v_user,left(trim(p_profession),120),left(trim(p_city),120),
    coalesce(p_service_areas,'{}'),p_employment_type,p_experience_years,
    coalesce(p_skills,'{}'),left(nullif(trim(p_availability),''),160),
    left(nullif(trim(p_note),''),1200)
  )
  on conflict (worker_user_id, (lower(profession)), (lower(city)), employment_type)
    where status in ('open','paused')
  do update set
    service_areas=excluded.service_areas,
    experience_years=excluded.experience_years,
    skills=excluded.skills,
    availability=excluded.availability,
    note=excluded.note,
    status='open',
    expires_at=now()+interval '30 days',
    updated_at=now()
  returning id into v_id;

  -- Notify only opted-in matching organizations; never include worker contact details.
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select distinct m.user_id,'worker-request:'||v_id::text,'system',
    'فرصة عامل جديدة تناسب نشاطك',
    'وصل طلب عمل جديد يطابق تخصص نشاطك ومناطق خدمتك. افتح بورصة فرص العمل للمراجعة.',
    'provider.html',jsonb_build_object('request_id',v_id)
  from public.organization_worker_preferences p
  join public.organizations o on o.id=p.organization_id and o.is_listed=true
    and o.account_type not in ('customer','delivery_company')
  join public.memberships m on m.organization_id=p.organization_id
  where p.is_accepting=true and m.member_role in ('owner','admin','manager')
    and lower(left(trim(p_profession),120))=any(
      select lower(u.value) from unnest(p.professions) as u(value)
    )
    and (
      lower(left(trim(p_city),120))=any(select lower(u.value) from unnest(p.service_areas) as u(value))
      or exists(select 1 from unnest(coalesce(p_service_areas,'{}')) as a(value)
        where lower(a.value)=any(select lower(u.value) from unnest(p.service_areas) as u(value)))
    )
    and p_employment_type=any(p.employment_types)
  on conflict(user_id,event_key) do nothing;

  return v_id;
end;
$$;

create or replace function public.list_my_maaref_worker_requests()
returns table(
  request_id uuid, profession text, city text, service_areas text[],
  employment_type text, experience_years numeric, skills text[],
  availability text, note text, status text, expires_at timestamptz,
  created_at timestamptz, interested_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_user uuid := (select auth.uid());
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  return query
  select r.id,r.profession,r.city,r.service_areas,r.employment_type,
    r.experience_years,r.skills,r.availability,r.note,r.status,r.expires_at,r.created_at,
    (select count(*) from public.maaref_worker_request_responses x
      where x.request_id=r.id and x.status in ('interested','invited'))
  from public.maaref_worker_requests r
  where r.worker_user_id=v_user
  order by r.created_at desc;
end;
$$;

create or replace function public.get_organization_worker_preferences(p_organization_id uuid)
returns table(is_accepting boolean,professions text[],service_areas text[],employment_types text[],updated_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null
    or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
    raise exception 'Organization manager access required' using errcode='42501';
  end if;
  return query
    select p.is_accepting,p.professions,p.service_areas,p.employment_types,p.updated_at
    from public.organization_worker_preferences p
    where p.organization_id=p_organization_id;
  if not found then
    return query select false,'{}'::text[],'{}'::text[],'{}'::text[],null::timestamptz;
  end if;
end;
$$;

create or replace function public.set_maaref_worker_request_status(
  p_request_id uuid,
  p_status text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := (select auth.uid());
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_status not in ('open','paused','closed') then
    raise exception 'Invalid request status';
  end if;
  update public.maaref_worker_requests
    set status=p_status,
        expires_at=case when p_status='open' then greatest(expires_at,now()+interval '30 days') else expires_at end,
        updated_at=now()
  where id=p_request_id and worker_user_id=v_user
    and status in ('open','paused');
  return found;
end;
$$;

create or replace function public.list_matching_maaref_worker_requests(p_organization_id uuid)
returns table(
  request_id uuid, profession text, city text, service_areas text[],
  employment_type text, experience_years numeric, skills text[],
  availability text, created_at timestamptz,
  response_id uuid, response_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null
    or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
    raise exception 'Organization manager access required' using errcode='42501';
  end if;
  return query
  select r.id,r.profession,r.city,r.service_areas,r.employment_type,
    r.experience_years,r.skills,r.availability,r.created_at,
    x.id,x.status
  from public.maaref_worker_requests r
  join public.organization_worker_preferences p
    on p.organization_id=p_organization_id and p.is_accepting=true
  join public.organizations o on o.id=p.organization_id and o.is_listed=true
    and o.account_type not in ('customer','delivery_company')
  left join public.maaref_worker_request_responses x
    on x.request_id=r.id and x.organization_id=p_organization_id
  where r.status='open' and r.expires_at>now()
    and lower(r.profession)=any(select lower(u.value) from unnest(p.professions) as u(value))
    and (
      lower(r.city)=any(select lower(u.value) from unnest(p.service_areas) as u(value))
      or exists(select 1 from unnest(r.service_areas) as a(value)
        where lower(a.value)=any(select lower(u.value) from unnest(p.service_areas) as u(value)))
    )
    and r.employment_type=any(p.employment_types)
  order by r.created_at desc
  limit 200;
end;
$$;

create or replace function public.respond_to_maaref_worker_request(
  p_organization_id uuid,
  p_request_id uuid,
  p_decision text,
  p_organization_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org uuid;
  v_user uuid := (select auth.uid());
  v_response uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_decision not in ('interested','invited','declined') then
    raise exception 'Invalid response';
  end if;
  if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
    raise exception 'Organization manager access required' using errcode='42501';
  end if;
  if not exists(
    select 1 from public.maaref_worker_requests r
    join public.organization_worker_preferences p
      on p.organization_id=p_organization_id and p.is_accepting=true
    join public.organizations o on o.id=p.organization_id and o.is_listed=true
      and o.account_type not in ('customer','delivery_company')
    where r.id=p_request_id and r.status='open' and r.expires_at>now()
      and lower(r.profession)=any(select lower(u.value) from unnest(p.professions) as u(value))
      and (
        lower(r.city)=any(select lower(u.value) from unnest(p.service_areas) as u(value))
        or exists(select 1 from unnest(r.service_areas) as a(value)
          where lower(a.value)=any(select lower(u.value) from unnest(p.service_areas) as u(value)))
      )
      and r.employment_type=any(p.employment_types)
  ) then
    raise exception 'Request is not an active match';
  end if;

  v_org := p_organization_id;

  insert into public.maaref_worker_request_responses(
    request_id,organization_id,responded_by,status,organization_note
  ) values (
    p_request_id,v_org,v_user,p_decision,left(nullif(trim(p_organization_note),''),800)
  )
  on conflict(request_id,organization_id) do update set
    status=excluded.status,organization_note=excluded.organization_note,
    responded_by=excluded.responded_by,updated_at=now()
  returning id into v_response;

  -- Notify the worker without revealing any contact details.
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select r.worker_user_id,'worker-request-response:'||v_response::text,'system',
    case p_decision when 'invited' then 'جهة مهتمة بطلب عملك'
      when 'interested' then 'جهة أبدت اهتمامًا بطلب عملك'
      else 'تحديث على طلب عملك' end,
    case p_decision when 'invited' then 'إحدى الجهات أرسلت لك دعوة لمتابعة طلب العمل.'
      when 'interested' then 'إحدى الجهات مهتمة بطلبك. يمكنك مراجعة التفاصيل والموافقة على التواصل.'
      else 'تم تحديث حالة رد إحدى الجهات على طلبك.' end,
    'customer.html',jsonb_build_object('request_id',r.id,'response_id',v_response,'status',p_decision)
  from public.maaref_worker_requests r where r.id=p_request_id
  on conflict(user_id,event_key) do nothing;

  return v_response;
end;
$$;

create or replace function public.list_my_maaref_worker_request_responses(
  p_request_id uuid
)
returns table(
  response_id uuid, organization_name text, status text,
  organization_note text, worker_contact_approved boolean, worker_contact_declined boolean, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null or not exists(
    select 1 from public.maaref_worker_requests r
    where r.id=p_request_id and r.worker_user_id=(select auth.uid())
  ) then
    raise exception 'Worker request access denied' using errcode='42501';
  end if;
  return query
    select x.id,o.name,x.status,x.organization_note,x.worker_contact_approved,x.worker_contact_declined,x.created_at
    from public.maaref_worker_request_responses x
    join public.organizations o on o.id=x.organization_id
    where x.request_id=p_request_id
    order by case x.status when 'invited' then 0 when 'interested' then 1 else 2 end,x.created_at desc;
end;
$$;

create or replace function public.set_maaref_worker_contact_consent(
  p_response_id uuid,
  p_approved boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_response record;
  v_conversation uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select x.id,x.organization_id,r.worker_user_id,x.status
    into v_response
  from public.maaref_worker_request_responses x
  join public.maaref_worker_requests r on r.id=x.request_id
  where x.id=p_response_id and r.worker_user_id=v_user
  for update of x;

  if not found or v_response.status not in ('interested','invited') then
    raise exception 'Response not found or not eligible';
  end if;

  update public.maaref_worker_request_responses
    set worker_contact_approved=coalesce(p_approved,false),
        worker_contact_declined=not coalesce(p_approved,false),updated_at=now()
  where id=p_response_id;

  if not coalesce(p_approved,false) then
    select c.id into v_conversation
    from public.maaref_conversations c
    where c.conversation_type='worker_organization'
      and c.organization_id=v_response.organization_id
      and c.customer_user_id=v_user;
    if v_conversation is not null then
      delete from public.maaref_conversation_participants
      where conversation_id=v_conversation and participant_role='provider';
    end if;
    return p_response_id;
  end if;

  insert into public.maaref_conversations(
    conversation_type,organization_id,customer_user_id,created_by
  ) values ('worker_organization',v_response.organization_id,v_user,v_user)
  on conflict (organization_id,customer_user_id)
    where conversation_type='worker_organization'
  do nothing
  returning id into v_conversation;

  if v_conversation is null then
    select c.id into v_conversation
    from public.maaref_conversations c
    where c.conversation_type='worker_organization'
      and c.organization_id=v_response.organization_id
      and c.customer_user_id=v_user
    limit 1;
  end if;

  insert into public.maaref_conversation_participants(
    conversation_id,user_id,participant_role
  ) values (v_conversation,v_user,'worker')
  on conflict do nothing;

  insert into public.maaref_conversation_participants(
    conversation_id,user_id,organization_id,participant_role
  )
  select v_conversation,m.user_id,v_response.organization_id,'provider'
  from public.memberships m
  where m.organization_id=v_response.organization_id
    and m.member_role in ('owner','admin','manager')
  on conflict do nothing;

  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select m.user_id,'worker-contact-approved:'||v_response.id::text,'system',
    'العامل وافق على التواصل',
    'وافق صاحب طلب العمل على فتح محادثة مع نشاطك. يمكنك متابعة التواصل داخل معارف.',
    'provider.html',jsonb_build_object('conversation_id',v_conversation,'response_id',v_response.id)
  from public.memberships m
  where m.organization_id=v_response.organization_id
    and m.member_role in ('owner','admin','manager')
  on conflict(user_id,event_key) do nothing;

  return v_conversation;
end;
$$;

create or replace function public.list_my_maaref_conversations()
returns table(
  conversation_id uuid, conversation_type text, service_request_id uuid,
  organization_id uuid, customer_user_id uuid, courier_user_id uuid,
  last_message_at timestamptz, unread_count bigint, other_party text
)
language sql
stable
security definer
set search_path = ''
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
   when c.conversation_type='worker_organization' then
    case when c.customer_user_id=(select auth.uid())
      then coalesce(o.name,'نشاط على معارف')
      else 'العامل' end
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

-- No provider-facing function returns worker phone/email. After consent, route both
-- parties into an authenticated private conversation; do not expose raw auth.users data.

revoke all on function public.upsert_organization_worker_preferences(uuid,boolean,text[],text[],text[]) from public,anon;
revoke all on function public.create_maaref_worker_request(text,text,text[],text,numeric,text[],text,text) from public,anon;
revoke all on function public.list_my_maaref_worker_requests() from public,anon;
revoke all on function public.get_organization_worker_preferences(uuid) from public,anon;
revoke all on function public.list_matching_maaref_worker_requests(uuid) from public,anon;
revoke all on function public.set_maaref_worker_request_status(uuid,text) from public,anon;
revoke all on function public.respond_to_maaref_worker_request(uuid,uuid,text,text) from public,anon;
revoke all on function public.list_my_maaref_worker_request_responses(uuid) from public,anon;
revoke all on function public.set_maaref_worker_contact_consent(uuid,boolean) from public,anon;
revoke all on function public.list_my_maaref_conversations() from public,anon;

grant execute on function public.upsert_organization_worker_preferences(uuid,boolean,text[],text[],text[]) to authenticated;
grant execute on function public.create_maaref_worker_request(text,text,text[],text,numeric,text[],text,text) to authenticated;
grant execute on function public.list_my_maaref_worker_requests() to authenticated;
grant execute on function public.get_organization_worker_preferences(uuid) to authenticated;
grant execute on function public.list_matching_maaref_worker_requests(uuid) to authenticated;
grant execute on function public.set_maaref_worker_request_status(uuid,text) to authenticated;
grant execute on function public.respond_to_maaref_worker_request(uuid,uuid,text,text) to authenticated;
grant execute on function public.list_my_maaref_worker_request_responses(uuid) to authenticated;
grant execute on function public.set_maaref_worker_contact_consent(uuid,boolean) to authenticated;
grant execute on function public.list_my_maaref_conversations() to authenticated;

-- REQUIRED BEFORE USE:
-- 1. Add explicit SQL tests for cross-tenant reads/writes, duplicate responses, withdrawn requests,
--    expired requests, paused requests, and concurrent submissions; verify the active-request
--    partial unique index and ON CONFLICT behavior under concurrent submissions.
-- 2. Add notification dispatch only after validating current notification triggers/permissions.
-- 3. Add audit events and retention/cleanup policy for expired worker requests.
-- 4. Review array matching, normalization, locale, and query plans against real production data.
-- 5. Test the consent-to-chat path end to end: only the worker can approve; only approved workers
--    and authorized organization managers become participants; withdrawal removes provider access;
--    verify chat listing, message authorization, notifications, and participant cleanup.
