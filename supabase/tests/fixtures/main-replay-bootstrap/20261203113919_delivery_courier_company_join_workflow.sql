
create table if not exists public.delivery_company_applications (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 status text not null default 'pending' check (status in ('pending','waitlisted','accepted','rejected','withdrawn')),
 applicant_note text,
 vehicle_type text,
 city text,
 experience_years numeric(4,1) check (experience_years is null or experience_years between 0 and 60),
 service_areas text[] not null default '{}',
 company_note text,
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create unique index if not exists delivery_company_applications_one_active
 on public.delivery_company_applications(organization_id,courier_user_id)
 where status in ('pending','waitlisted');
create index if not exists delivery_company_applications_org_status_created
 on public.delivery_company_applications(organization_id,status,created_at desc);
create index if not exists delivery_company_applications_courier_created
 on public.delivery_company_applications(courier_user_id,created_at desc);
alter table public.delivery_company_applications enable row level security;
revoke all on public.delivery_company_applications from anon, authenticated;

create table if not exists public.delivery_company_application_events (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null references public.delivery_company_applications(id) on delete cascade,
 actor_user_id uuid references auth.users(id) on delete set null,
 from_status text,
 to_status text not null,
 note text,
 created_at timestamptz not null default now()
);
alter table public.delivery_company_application_events enable row level security;
revoke all on public.delivery_company_application_events from anon, authenticated;

create or replace function public.list_available_delivery_companies()
returns table(
 organization_id uuid, company_name text, description text, city text,
 phone text, whatsapp_phone text, service_areas text[], specialties text[],
 is_verified boolean, application_status text, application_id uuid, application_created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select o.id,o.name,o.description,o.city,o.phone,o.whatsapp_phone,o.service_areas,o.specialties,o.is_verified,
        a.status,a.id,a.created_at
 from public.organizations o
 left join lateral (
   select x.status,x.id,x.created_at from public.delivery_company_applications x
   where x.organization_id=o.id and x.courier_user_id=v_user
   order by x.created_at desc limit 1
 ) a on true
 where o.account_type='delivery_company' and o.is_listed=true
   and not exists(select 1 from public.memberships m where m.organization_id=o.id and m.user_id=v_user)
 order by o.is_verified desc,o.name;
end;
$$;

create or replace function public.submit_delivery_company_application(
 p_organization_id uuid,p_applicant_note text default null,p_vehicle_type text default null,
 p_city text default null,p_experience_years numeric default null,p_service_areas text[] default '{}'
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_id uuid; v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company' and is_listed=true) then
  raise exception 'Delivery company is unavailable';
 end if;
 if exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_user) then
  raise exception 'You are already a member of this company';
 end if;
 if p_experience_years is not null and p_experience_years not between 0 and 60 then raise exception 'Invalid experience years'; end if;
 select id,status into v_id,v_status from public.delivery_company_applications
 where organization_id=p_organization_id and courier_user_id=v_user and status in ('pending','waitlisted')
 order by created_at desc limit 1;
 if v_id is not null then return v_id; end if;
 insert into public.delivery_company_applications(
  organization_id,courier_user_id,applicant_note,vehicle_type,city,experience_years,service_areas,status
 ) values(
  p_organization_id,v_user,left(nullif(trim(p_applicant_note),''),1200),
  left(nullif(trim(p_vehicle_type),''),80),left(nullif(trim(p_city),''),120),
  p_experience_years,coalesce(p_service_areas,'{}'),'pending'
 ) returning id into v_id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(v_id,v_user,null,'pending','تم إرسال طلب الانضمام');
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'delivery_join_request:'||v_id::text,'delivery','طلب انضمام مندوب جديد',
  'مندوب جديد أرسل طلبًا للانضمام إلى شركة '||o.name,
  'provider.html',jsonb_build_object('organization_id',o.id,'application_id',v_id)
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.organization_id=p_organization_id and m.member_role in ('owner','admin','manager');
 return v_id;
end;
$$;

create or replace function public.list_my_delivery_company_applications()
returns table(
 application_id uuid,organization_id uuid,company_name text,company_city text,
 status text,applicant_note text,company_note text,created_at timestamptz,updated_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select a.id,a.organization_id,o.name,o.city,a.status,a.applicant_note,a.company_note,a.created_at,a.updated_at
 from public.delivery_company_applications a join public.organizations o on o.id=a.organization_id
 where a.courier_user_id=v_user order by a.created_at desc;
end;
$$;

create or replace function public.withdraw_delivery_company_application(p_application_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_app public.delivery_company_applications%rowtype; v_user uuid := (select auth.uid());
begin
 select * into v_app from public.delivery_company_applications where id=p_application_id and courier_user_id=v_user for update;
 if v_user is null or v_app.id is null then raise exception 'Application not found' using errcode='42501'; end if;
 if v_app.status not in ('pending','waitlisted') then raise exception 'Only pending or waitlisted applications can be withdrawn'; end if;
 update public.delivery_company_applications set status='withdrawn',updated_at=now() where id=v_app.id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(v_app.id,v_user,v_app.status,'withdrawn','سحب المندوب طلب الانضمام');
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'delivery_application_withdrawn:'||v_app.id::text,'delivery','تم سحب طلب انضمام',
  'قام المندوب بسحب طلب الانضمام إلى شركتك.','provider.html',
  jsonb_build_object('organization_id',v_app.organization_id,'application_id',v_app.id)
 from public.memberships m where m.organization_id=v_app.organization_id and m.member_role in ('owner','admin','manager');
end;
$$;

create or replace function public.list_delivery_company_applications(p_organization_id uuid)
returns table(
 application_id uuid,courier_user_id uuid,email text,full_name text,phone text,
 status text,applicant_note text,vehicle_type text,city text,experience_years numeric,
 service_areas text[],company_note text,created_at timestamptz,updated_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company required';
 end if;
 return query
 select a.id,a.courier_user_id,u.email::text,pr.full_name,pr.phone,a.status,a.applicant_note,
  a.vehicle_type,a.city,a.experience_years,a.service_areas,a.company_note,a.created_at,a.updated_at
 from public.delivery_company_applications a
 join auth.users u on u.id=a.courier_user_id
 left join public.profiles pr on pr.id=a.courier_user_id
 where a.organization_id=p_organization_id
 order by case a.status when 'pending' then 0 when 'waitlisted' then 1 when 'accepted' then 2 else 3 end,a.created_at desc;
end;
$$;

create or replace function public.review_delivery_company_application(
 p_application_id uuid,p_decision text,p_company_note text default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_app public.delivery_company_applications%rowtype; v_org public.organizations%rowtype; v_actor uuid := (select auth.uid());
begin
 select * into v_app from public.delivery_company_applications where id=p_application_id for update;
 if v_actor is null or v_app.id is null or not private.has_org_role(v_app.organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','rejected','waitlisted') then raise exception 'Invalid application decision'; end if;
 if v_app.status not in ('pending','waitlisted') then raise exception 'This application has already been processed'; end if;
 select * into v_org from public.organizations where id=v_app.organization_id;
 if p_decision='accepted' then
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_app.organization_id,v_app.courier_user_id,'staff')
  on conflict(organization_id,user_id) do nothing;
  insert into public.delivery_courier_presence(organization_id,user_id,is_available)
  values(v_app.organization_id,v_app.courier_user_id,false)
  on conflict(organization_id,user_id) do nothing;
 end if;
 update public.delivery_company_applications set status=p_decision,
  company_note=left(nullif(trim(p_company_note),''),1200),reviewed_by=v_actor,reviewed_at=now(),updated_at=now()
 where id=p_application_id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(p_application_id,v_actor,v_app.status,p_decision,left(nullif(trim(p_company_note),''),1200));
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_app.courier_user_id,'delivery_application_decision:'||v_app.id::text,'delivery',
  case p_decision when 'accepted' then 'تم قبول طلب انضمامك' when 'waitlisted' then 'تم وضعك في قائمة الانتظار' else 'تم رفض طلب انضمامك' end,
  case p_decision when 'accepted' then 'وافقت شركة '||v_org.name||' على انضمامك. يمكنك الآن فتح بوابة المندوب واختيار الشركة.' when 'waitlisted' then 'وضعت شركة '||v_org.name||' طلبك في قائمة الانتظار.' else 'راجِع ملاحظة الشركة لمعرفة سبب القرار.' end,
  'courier.html',jsonb_build_object('organization_id',v_app.organization_id,'application_id',v_app.id,'status',p_decision,'company_note',nullif(trim(p_company_note),'')));
 return jsonb_build_object('success',true,'application_id',p_application_id,'status',p_decision,'organization_id',v_app.organization_id);
end;
$$;

revoke all on function public.list_available_delivery_companies() from public,anon;
revoke all on function public.submit_delivery_company_application(uuid,text,text,text,numeric,text[]) from public,anon;
revoke all on function public.list_my_delivery_company_applications() from public,anon;
revoke all on function public.withdraw_delivery_company_application(uuid) from public,anon;
revoke all on function public.list_delivery_company_applications(uuid) from public,anon;
revoke all on function public.review_delivery_company_application(uuid,text,text) from public,anon;
grant execute on function public.list_available_delivery_companies() to authenticated;
grant execute on function public.submit_delivery_company_application(uuid,text,text,text,numeric,text[]) to authenticated;
grant execute on function public.list_my_delivery_company_applications() to authenticated;
grant execute on function public.withdraw_delivery_company_application(uuid) to authenticated;
grant execute on function public.list_delivery_company_applications(uuid) to authenticated;
grant execute on function public.review_delivery_company_application(uuid,text,text) to authenticated;
