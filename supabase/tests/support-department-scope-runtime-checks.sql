-- Disposable behavioral test for the department predicate used by support RPCs.
-- This file is executed only in the isolated PostgreSQL CI service.
insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000011','scope-agent-a@example.invalid'),
 ('00000000-0000-0000-0000-000000000012','scope-agent-b@example.invalid'),
 ('00000000-0000-0000-0000-000000000013','scope-agent-general@example.invalid'),
 ('00000000-0000-0000-0000-000000000014','scope-agent-all@example.invalid')
on conflict (id) do nothing;

create or replace function private.is_support_agent_for_department(
  p_user_id uuid,
  p_department text
) returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select p_user_id is not null
    and p_department is not null
    and exists (
      select 1
      from public.platform_admin_staff s
      where s.user_id = p_user_id
        and s.is_active
        and 'support.read' = any(s.permissions)
        and (
          s.support_departments @> array['all']::text[]
          or s.support_departments @> array[p_department]::text[]
          or s.support_departments @> array['general']::text[]
        )
    );
$function$;

insert into public.platform_admin_staff
 (user_id,permissions,is_active,granted_by,support_departments)
values
 ('00000000-0000-0000-0000-000000000011',array['support.read'],true,'00000000-0000-0000-0000-000000000001',array['delivery']),
 ('00000000-0000-0000-0000-000000000012',array['support.read'],true,'00000000-0000-0000-0000-000000000001',array['finance']),
 ('00000000-0000-0000-0000-000000000013',array['support.read'],true,'00000000-0000-0000-0000-000000000001',array['general']),
 ('00000000-0000-0000-0000-000000000014',array['support.read'],true,'00000000-0000-0000-0000-000000000001',array['all'])
on conflict (user_id) do update set
 permissions=excluded.permissions,is_active=excluded.is_active,
 support_departments=excluded.support_departments;

do $test$
begin
 if not private.is_support_agent_for_department('00000000-0000-0000-0000-000000000011','delivery') then
   raise exception 'matching department should be allowed';
 end if;
 if private.is_support_agent_for_department('00000000-0000-0000-0000-000000000011','finance') then
   raise exception 'cross-department access must be denied';
 end if;
 if not private.is_support_agent_for_department('00000000-0000-0000-0000-000000000013','finance') then
   raise exception 'general scope should be allowed';
 end if;
 if not private.is_support_agent_for_department('00000000-0000-0000-0000-000000000014','finance') then
   raise exception 'all-department scope should be allowed';
 end if;
 update public.platform_admin_staff set is_active=false
 where user_id='00000000-0000-0000-0000-000000000011';
 if private.is_support_agent_for_department('00000000-0000-0000-0000-000000000011','delivery') then
   raise exception 'inactive staff must immediately lose access';
 end if;
 update public.platform_admin_staff set permissions=array['reports.read']
 where user_id='00000000-0000-0000-0000-000000000013';
 if private.is_support_agent_for_department('00000000-0000-0000-0000-000000000013','finance') then
   raise exception 'staff without support.read must be denied';
 end if;
 if private.is_support_agent_for_department(null,'finance')
    or private.is_support_agent_for_department('00000000-0000-0000-0000-000000000014',null) then
   raise exception 'null identity and department must be denied';
 end if;
end;
$test$;

select 'support department predicate runtime checks: PASS' as result;
