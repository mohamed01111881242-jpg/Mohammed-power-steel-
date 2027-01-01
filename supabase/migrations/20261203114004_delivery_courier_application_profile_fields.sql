
alter table public.delivery_company_applications
 add column if not exists applicant_name text,
 add column if not exists applicant_phone text;

drop function if exists public.submit_delivery_company_application(uuid,text,text,text,numeric,text[]);
create function public.submit_delivery_company_application(
 p_organization_id uuid,p_applicant_note text default null,p_vehicle_type text default null,
 p_city text default null,p_experience_years numeric default null,p_service_areas text[] default '{}',
 p_applicant_name text default null,p_applicant_phone text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company' and is_listed=true) then
  raise exception 'Delivery company is unavailable';
 end if;
 if exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_user) then
  raise exception 'You are already a member of this company';
 end if;
 if p_experience_years is not null and p_experience_years not between 0 and 60 then raise exception 'Invalid experience years'; end if;
 select id into v_id from public.delivery_company_applications
 where organization_id=p_organization_id and courier_user_id=v_user and status in ('pending','waitlisted')
 order by created_at desc limit 1;
 if v_id is not null then return v_id; end if;
 insert into public.delivery_company_applications(
  organization_id,courier_user_id,applicant_name,applicant_phone,applicant_note,
  vehicle_type,city,experience_years,service_areas,status
 ) values(
  p_organization_id,v_user,left(nullif(trim(p_applicant_name),''),120),
  left(nullif(trim(p_applicant_phone),''),30),left(nullif(trim(p_applicant_note),''),1200),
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
 select a.id,a.courier_user_id,u.email::text,coalesce(a.applicant_name,pr.full_name),coalesce(a.applicant_phone,pr.phone),
  a.status,a.applicant_note,a.vehicle_type,a.city,a.experience_years,a.service_areas,a.company_note,a.created_at,a.updated_at
 from public.delivery_company_applications a
 join auth.users u on u.id=a.courier_user_id
 left join public.profiles pr on pr.id=a.courier_user_id
 where a.organization_id=p_organization_id
 order by case a.status when 'pending' then 0 when 'waitlisted' then 1 when 'accepted' then 2 else 3 end,a.created_at desc;
end;
$$;

revoke all on function public.submit_delivery_company_application(uuid,text,text,text,numeric,text[],text,text) from public,anon;
grant execute on function public.submit_delivery_company_application(uuid,text,text,text,numeric,text[],text,text) to authenticated;
