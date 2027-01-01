
alter table public.memberships add column if not exists member_code text;
create unique index if not exists memberships_member_code_unique on public.memberships(member_code) where member_code is not null;
create or replace function public.assign_membership_code()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_code text;
begin
 if new.member_role='owner' then return new; end if;
 if new.member_code is null or btrim(new.member_code)='' then
  loop
   v_code := 'MRF-'||upper(substr(encode(extensions.gen_random_bytes(5),'hex'),1,10));
   exit when not exists(select 1 from public.memberships where member_code=v_code);
  end loop;
  new.member_code:=v_code;
 end if;
 return new;
end;
$$;
drop trigger if exists trg_assign_membership_code on public.memberships;
create trigger trg_assign_membership_code before insert or update of member_role on public.memberships
for each row execute function public.assign_membership_code();
update public.memberships set member_code='MRF-'||upper(substr(encode(extensions.gen_random_bytes(5),'hex'),1,10))
where member_role<>'owner' and member_code is null;

create or replace function public.request_courier_payout(
 p_organization_id uuid,p_amount_egp numeric,p_note text default null,p_member_code text default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_available numeric; v_id uuid; v_expected text;
begin
 if v_user is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 select member_code into v_expected from public.memberships
 where organization_id=p_organization_id and user_id=v_user;
 if v_expected is null or p_member_code is null or upper(trim(p_member_code))<>upper(v_expected) then
  raise exception 'Invalid employee membership code' using errcode='42501';
 end if;
 perform 1 from public.memberships where organization_id=p_organization_id and user_id=v_user for update;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'Enter a valid payout amount'; end if;
 select coalesce(sum(amount_egp),0) into v_available from public.courier_wallet_ledger
 where organization_id=p_organization_id and courier_user_id=v_user and status='posted';
 v_available:=v_available-coalesce((select sum(amount_egp) from public.courier_payout_requests
  where organization_id=p_organization_id and courier_user_id=v_user and status in ('pending','approved')),0);
 if p_amount_egp>v_available then raise exception 'Payout exceeds available balance'; end if;
 insert into public.courier_payout_requests(organization_id,courier_user_id,amount_egp,payout_note)
 values(p_organization_id,v_user,p_amount_egp,nullif(trim(p_note),'')) returning id into v_id;
 return v_id;
end;
$$;

create table if not exists public.organization_job_applications(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 applicant_user_id uuid not null references auth.users(id) on delete cascade,
 job_title text,
 applicant_name text,
 applicant_phone text,
 applicant_note text,
 experience_years numeric(4,1) check(experience_years is null or experience_years between 0 and 60),
 skills text[] not null default '{}',
 status text not null default 'pending' check(status in ('pending','waitlisted','accepted','rejected','withdrawn')),
 organization_note text,
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create unique index if not exists organization_job_applications_active_unique
 on public.organization_job_applications(organization_id,applicant_user_id,coalesce(job_title,''))
 where status in ('pending','waitlisted');
create index if not exists organization_job_applications_org_status
 on public.organization_job_applications(organization_id,status,created_at desc);
alter table public.organization_job_applications enable row level security;
revoke all on public.organization_job_applications from public,anon,authenticated;

create or replace function public.list_open_job_organizations()
returns table(organization_id uuid,organization_name text,account_type text,description text,city text,
 service_areas text[],is_verified boolean,application_id uuid,application_status text,job_title text)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query select o.id,o.name,o.account_type,o.description,o.city,o.service_areas,o.is_verified,
  a.id,a.status,a.job_title
 from public.organizations o
 left join lateral(select x.id,x.status,x.job_title from public.organization_job_applications x
  where x.organization_id=o.id and x.applicant_user_id=v_user order by x.created_at desc limit 1) a on true
 where o.is_listed=true and o.account_type in ('company','workshop','business','service_provider')
 and not exists(select 1 from public.memberships m where m.organization_id=o.id and m.user_id=v_user)
 order by o.is_verified desc,o.name;
end;
$$;

create or replace function public.submit_organization_job_application(
 p_organization_id uuid,p_job_title text default null,p_applicant_name text default null,
 p_applicant_phone text default null,p_applicant_note text default null,
 p_experience_years numeric default null,p_skills text[] default '{}'
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid());v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and is_listed=true and account_type in ('company','workshop','business','service_provider')) then
  raise exception 'Organization is not accepting applications';
 end if;
 if exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_user) then raise exception 'Already a member'; end if;
 if p_experience_years is not null and p_experience_years not between 0 and 60 then raise exception 'Invalid experience'; end if;
 select id into v_id from public.organization_job_applications
 where organization_id=p_organization_id and applicant_user_id=v_user and coalesce(job_title,'')=coalesce(p_job_title,'')
 and status in ('pending','waitlisted') limit 1;
 if v_id is not null then return v_id; end if;
 insert into public.organization_job_applications(organization_id,applicant_user_id,job_title,applicant_name,applicant_phone,applicant_note,experience_years,skills)
 values(p_organization_id,v_user,left(nullif(trim(p_job_title),''),120),left(nullif(trim(p_applicant_name),''),120),
 left(nullif(trim(p_applicant_phone),''),30),left(nullif(trim(p_applicant_note),''),1200),p_experience_years,coalesce(p_skills,'{}'))
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'job_application:'||v_id::text,'organization','طلب توظيف جديد',
 'تم استلام طلب انضمام جديد إلى '||o.name,'provider.html',jsonb_build_object('organization_id',o.id,'application_id',v_id)
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.organization_id=p_organization_id and m.member_role in ('owner','admin','manager');
 return v_id;
end;
$$;

create or replace function public.list_organization_job_applications(p_organization_id uuid)
returns table(application_id uuid,applicant_user_id uuid,email text,applicant_name text,applicant_phone text,
 job_title text,applicant_note text,experience_years numeric,skills text[],status text,organization_note text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 return query select a.id,a.applicant_user_id,u.email::text,a.applicant_name,a.applicant_phone,a.job_title,
 a.applicant_note,a.experience_years,a.skills,a.status,a.organization_note,a.created_at
 from public.organization_job_applications a join auth.users u on u.id=a.applicant_user_id
 where a.organization_id=p_organization_id
 order by case a.status when 'pending' then 0 when 'waitlisted' then 1 when 'accepted' then 2 else 3 end,a.created_at desc;
end;
$$;

create or replace function public.review_organization_job_application(
 p_application_id uuid,p_decision text,p_organization_note text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare a public.organization_job_applications%rowtype;v_actor uuid:=(select auth.uid());v_name text;
begin
 select * into a from public.organization_job_applications where id=p_application_id for update;
 if v_actor is null or a.id is null or not private.has_org_role(a.organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','rejected','waitlisted') then raise exception 'Invalid decision'; end if;
 if a.status not in ('pending','waitlisted') then raise exception 'Application already processed'; end if;
 if p_decision='accepted' then
  insert into public.memberships(organization_id,user_id,member_role) values(a.organization_id,a.applicant_user_id,'staff')
  on conflict(organization_id,user_id) do nothing;
 end if;
 update public.organization_job_applications set status=p_decision,organization_note=left(nullif(trim(p_organization_note),''),1200),
 reviewed_by=v_actor,reviewed_at=now(),updated_at=now() where id=a.id;
 select name into v_name from public.organizations where id=a.organization_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(a.applicant_user_id,'job_application_decision:'||a.id::text,'organization',
 case p_decision when 'accepted' then 'تم قبول طلب انضمامك' when 'waitlisted' then 'تم وضع طلبك في الانتظار' else 'تم رفض طلبك' end,
 'ردت جهة '||v_name||' على طلبك: '||case p_decision when 'accepted' then 'مقبول' when 'waitlisted' then 'قائمة الانتظار' else 'مرفوض' end,
 'courier.html',jsonb_build_object('organization_id',a.organization_id,'application_id',a.id,'status',p_decision,'member_code',(select member_code from public.memberships where organization_id=a.organization_id and user_id=a.applicant_user_id)));
 return jsonb_build_object('success',true,'status',p_decision);
end;
$$;

revoke all on function public.list_open_job_organizations() from public,anon;
revoke all on function public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) from public,anon;
revoke all on function public.list_organization_job_applications(uuid) from public,anon;
revoke all on function public.review_organization_job_application(uuid,text,text) from public,anon;
grant execute on function public.list_open_job_organizations() to authenticated;
grant execute on function public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) to authenticated;
grant execute on function public.list_organization_job_applications(uuid) to authenticated;
grant execute on function public.review_organization_job_application(uuid,text,text) to authenticated;
