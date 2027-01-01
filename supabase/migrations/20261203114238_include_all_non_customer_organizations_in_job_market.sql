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
 where o.is_listed=true and o.account_type not in ('customer','delivery_company')
 and not exists(select 1 from public.memberships m where m.organization_id=o.id and m.user_id=v_user)
 order by o.is_verified desc,o.name;
end;
$$;