-- Align direct job-application RPCs with the current organizations.account_type constraint.
-- This fixes listed organizations that appeared in the applicant directory but were rejected
-- by submit_organization_job_application because the RPC still used legacy account types.
-- Delivery companies retain their dedicated courier onboarding flow; customers are excluded.

create or replace function public.list_open_job_organizations()
returns table(
  organization_id uuid,
  organization_name text,
  account_type text,
  description text,
  city text,
  service_areas text[],
  is_verified boolean,
  application_id uuid,
  application_status text,
  job_title text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  return query
  select
    o.id,
    o.name,
    o.account_type,
    o.description,
    o.city,
    o.service_areas,
    o.is_verified,
    a.id,
    a.status,
    a.job_title
  from public.organizations o
  left join lateral (
    select x.id, x.status, x.job_title
    from public.organization_job_applications x
    where x.organization_id = o.id
      and x.applicant_user_id = v_user
    order by x.created_at desc
    limit 1
  ) a on true
  where o.is_listed = true
    and o.account_type in ('company','contractor','workshop','factory','professional','supplier','restaurant')
    and not exists (
      select 1
      from public.memberships m
      where m.organization_id = o.id
        and m.user_id = v_user
    )
  order by o.is_verified desc, o.name;
end;
$function$;

create or replace function public.submit_organization_job_application(
  p_organization_id uuid,
  p_job_title text default null,
  p_applicant_name text default null,
  p_applicant_phone text default null,
  p_applicant_note text default null,
  p_experience_years numeric default null,
  p_skills text[] default '{}'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.organizations
    where id = p_organization_id
      and is_listed = true
      and account_type in ('company','contractor','workshop','factory','professional','supplier','restaurant')
  ) then
    raise exception 'Organization is not accepting applications';
  end if;

  if exists (
    select 1
    from public.memberships
    where organization_id = p_organization_id
      and user_id = v_user
  ) then
    raise exception 'Already a member';
  end if;

  if p_experience_years is not null and p_experience_years not between 0 and 60 then
    raise exception 'Invalid experience';
  end if;

  select id into v_id
  from public.organization_job_applications
  where organization_id = p_organization_id
    and applicant_user_id = v_user
    and coalesce(job_title, '') = coalesce(p_job_title, '')
    and status in ('pending', 'waitlisted')
  limit 1;

  if v_id is not null then
    return v_id;
  end if;

  insert into public.organization_job_applications(
    organization_id,
    applicant_user_id,
    job_title,
    applicant_name,
    applicant_phone,
    applicant_note,
    experience_years,
    skills
  )
  values (
    p_organization_id,
    v_user,
    left(nullif(trim(p_job_title), ''), 120),
    left(nullif(trim(p_applicant_name), ''), 120),
    left(nullif(trim(p_applicant_phone), ''), 30),
    left(nullif(trim(p_applicant_note), ''), 1200),
    p_experience_years,
    coalesce(p_skills, '{}')
  )
  returning id into v_id;

  insert into public.maaref_notifications(
    user_id, event_key, category, title, body, target_path, payload
  )
  select
    m.user_id,
    'job_application:' || v_id::text,
    'organization',
    'طلب توظيف جديد',
    'تم استلام طلب انضمام جديد إلى ' || o.name,
    'provider.html',
    jsonb_build_object('organization_id', o.id, 'application_id', v_id)
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  where m.organization_id = p_organization_id
    and m.member_role in ('owner','admin','manager');

  return v_id;
end;
$function$;

revoke all on function public.list_open_job_organizations() from public, anon;
grant execute on function public.list_open_job_organizations() to authenticated;

revoke all on function public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) from public, anon;
grant execute on function public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) to authenticated;
